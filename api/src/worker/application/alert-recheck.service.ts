import { Inject, Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';

import { JOURNEY_TRANSIT_PORT, JourneyTransitPort } from '../../journeys/domain/journeys.ports';
import type { JourneyPlanRequest } from '../../provider-gateway/domain/provider.types';
import { PrismaService } from '../../shared/database/prisma.service';

/** Cambio mínimo (minutos) para considerar material una nueva recomendación. */
export const MATERIAL_CHANGE_MIN = 3;
const RECHECK_TIMEOUT_MS = 8_000;

export type RecheckOutcome =
  | { status: 'NOT_APPLICABLE' }
  | { status: 'UNVERIFIED' }
  | { status: 'UNCHANGED'; leaveAt: string }
  | { status: 'CHANGED'; previousLeaveAt: string; currentLeaveAt: string; deltaMin: number };

interface PlanRow {
  time_mode: string;
  requested_time: Date | null;
  preference: string;
  max_walk_min: number;
  extra_safety_margin_min: number;
  recommended_leave_at: Date | null;
  o_lat: number;
  o_lon: number;
  d_lat: number;
  d_lon: number;
}

/**
 * RF-043/044: antes de notificar, vuelve a planificar con la misma solicitud
 * guardada y compara la hora de salida recomendada. Nunca afirma que todo sigue
 * igual si no pudo verificarlo (`UNVERIFIED`), y no persiste el plan de prueba.
 */
@Injectable()
export class AlertRecheckService {
  constructor(
    private readonly prisma: PrismaService,
    @Inject(JOURNEY_TRANSIT_PORT) private readonly transit: JourneyTransitPort,
  ) {}

  async recheck(journeyPlanId: string, now: Date): Promise<RecheckOutcome> {
    const rows = await this.prisma.$queryRaw<PlanRow[]>(Prisma.sql`
      SELECT time_mode, requested_time, preference, max_walk_min, extra_safety_margin_min,
             recommended_leave_at,
             ST_Y(origin::geometry)::float8 AS o_lat, ST_X(origin::geometry)::float8 AS o_lon,
             ST_Y(destination::geometry)::float8 AS d_lat, ST_X(destination::geometry)::float8 AS d_lon
      FROM journey_plans WHERE id = ${journeyPlanId}::uuid`);
    const row = rows[0];
    // Sin hora recomendada original o con «salir ahora» no hay nada comparable.
    if (row === undefined || row.recommended_leave_at === null || row.time_mode === 'LEAVE_NOW') {
      return { status: 'NOT_APPLICABLE' };
    }
    // Un plan para una hora ya pasada no se puede volver a evaluar con sentido.
    if (row.requested_time !== null && row.requested_time.getTime() <= now.getTime()) {
      return { status: 'UNVERIFIED' };
    }

    const request: JourneyPlanRequest = {
      origin: { lat: Number(row.o_lat), lon: Number(row.o_lon) },
      destination: { lat: Number(row.d_lat), lon: Number(row.d_lon) },
      timeMode: row.time_mode as JourneyPlanRequest['timeMode'],
      time: row.requested_time?.toISOString() ?? null,
      preference: row.preference as NonNullable<JourneyPlanRequest['preference']>,
      maxWalkMin: row.max_walk_min,
      extraSafetyMarginMin: row.extra_safety_margin_min,
    };

    let current: string | null;
    try {
      const plan = await withTimeout(this.transit.plan(request), RECHECK_TIMEOUT_MS);
      current = plan.recommendedLeaveAt;
    } catch {
      return { status: 'UNVERIFIED' };
    }
    if (current === null || Number.isNaN(Date.parse(current))) return { status: 'UNVERIFIED' };

    const previous = row.recommended_leave_at.toISOString();
    const deltaMin = Math.round((Date.parse(current) - row.recommended_leave_at.getTime()) / 60_000);
    return Math.abs(deltaMin) >= MATERIAL_CHANGE_MIN
      ? { status: 'CHANGED', previousLeaveAt: previous, currentLeaveAt: new Date(current).toISOString(), deltaMin }
      : { status: 'UNCHANGED', leaveAt: previous };
  }
}

async function withTimeout<T>(promise: Promise<T>, ms: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Error('recheck timeout')), ms);
  });
  try {
    return await Promise.race([promise, timeout]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

const GUAYAQUIL_TZ = 'America/Guayaquil';

/** Hora local de Guayaquil (MVP de una sola ciudad) como HH:mm. */
export function formatLocalTime(iso: string): string {
  return new Intl.DateTimeFormat('es-EC', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: GUAYAQUIL_TZ }).format(new Date(iso));
}

export interface AlertCopy {
  title: string;
  body: string;
  payload: Record<string, unknown>;
}

/** Texto del aviso según el resultado de la verificación (RF-044). */
export function alertCopy(alertId: string, journeyPlanId: string | null, outcome: RecheckOutcome): AlertCopy {
  const base = { alertId, ...(journeyPlanId === null ? {} : { planId: journeyPlanId }) };
  switch (outcome.status) {
    case 'CHANGED': {
      const direction = outcome.deltaMin > 0 ? 'más tarde' : 'más temprano';
      return {
        title: 'Cambió tu hora de salida',
        body: `Ahora recomendamos salir a las ${formatLocalTime(outcome.currentLeaveAt)} (antes ${formatLocalTime(outcome.previousLeaveAt)}, ${Math.abs(outcome.deltaMin)} min ${direction}).`,
        payload: { ...base, verification: 'CHANGED', previousLeaveAt: outcome.previousLeaveAt, currentLeaveAt: outcome.currentLeaveAt, deltaMin: outcome.deltaMin },
      };
    }
    case 'UNCHANGED':
      return { title: 'Hora de salir', body: `Tu salida recomendada de las ${formatLocalTime(outcome.leaveAt)} sigue vigente.`, payload: { ...base, verification: 'UNCHANGED', leaveAt: outcome.leaveAt } };
    case 'UNVERIFIED':
      return { title: 'Hora de salir', body: 'Tu aviso de salida está listo. No pudimos verificar las condiciones actuales; revisa antes de salir.', payload: { ...base, verification: 'UNVERIFIED' } };
    default:
      return { title: 'Hora de salir', body: 'Tu aviso de salida está listo.', payload: base };
  }
}
