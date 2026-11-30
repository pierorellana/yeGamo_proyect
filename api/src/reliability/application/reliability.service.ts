import { Injectable, Logger } from '@nestjs/common';

import { IdentityService } from '../../identity/application/identity.service';
import type { JourneyOption, Reliability } from '../../provider-gateway/domain/provider.types';
import { computeMetric, Observation, optionReliability, RELIABILITY_RULES, TimeWindow, windowOf, withExplanation } from '../domain/reliability';
import { PrismaReliabilityRepository } from '../infrastructure/prisma-reliability.repository';

@Injectable()
export class ReliabilityService {
  private readonly logger = new Logger(ReliabilityService.name);

  constructor(
    private readonly store: PrismaReliabilityRepository,
    private readonly identity: IdentityService,
  ) {}

  /**
   * RF-080: keeps what a finished journey taught us about its transit legs, only with the
   * user's location-history consent. Never blocks or fails the journey itself.
   */
  async recordCompletedJourney(userId: string, journeyId: string): Promise<number> {
    try {
      if (!(await this.identity.hasLocationConsent(userId))) return 0;
      return await this.store.recordJourney(userId, journeyId);
    } catch (error) {
      this.logger.warn('No se pudieron registrar observaciones del viaje ' + journeyId + ': ' + (error instanceof Error ? error.message : String(error)));
      return 0;
    }
  }

  /** RF-081: aggregates observations per route, weekday and half hour. */
  async recompute(now: Date = new Date()): Promise<number> {
    const since = new Date(now.getTime() - RELIABILITY_RULES.windowDays * 86_400_000);
    const rows = await this.store.observationsSince(since);
    const groups = new Map<string, { routeId: string; directionId: string; window: TimeWindow; observations: Observation[] }>();
    for (const row of rows) {
      const window = windowOf(row.observedAt);
      const key = [row.routeId, row.directionId, window.dayOfWeek, window.bucket].join('|');
      const group = groups.get(key) ?? { routeId: row.routeId, directionId: row.directionId, window, observations: [] };
      group.observations.push({ observedAt: row.observedAt, expectedSec: row.expectedSec, actualSec: row.actualSec });
      groups.set(key, group);
    }
    const validUntil = new Date(now.getTime() + RELIABILITY_RULES.validityHours * 3_600_000);
    for (const group of groups.values()) {
      await this.store.upsertMetric(group.routeId, group.directionId, group.window, computeMetric(group.observations, now), now, validUntil);
    }
    await this.store.expireOlderThan(now);
    return groups.size;
  }

  /**
   * RF-082/083: fills each option's reliability from stored metrics. Without enough
   * evidence the score stays null and the explanation says why.
   */
  async enrich(options: readonly JourneyOption[], at: Date = new Date()): Promise<JourneyOption[]> {
    const window = windowOf(at);
    const routeIds = [...new Set(options.flatMap((option) => option.legs.map((leg) => leg.routeId)).filter((id): id is string => id !== null))];
    let metrics = new Map<string, { score: number | null; sampleSize: number }>();
    try {
      metrics = new Map((await this.store.metricsFor(routeIds, window, new Date())).map((metric) => [metric.routeId, metric]));
    } catch (error) {
      this.logger.warn('Métricas de fiabilidad no disponibles: ' + (error instanceof Error ? error.message : String(error)));
    }
    return options.map((option) => {
      const transitLegs = option.legs.filter((leg) => leg.mode === 'TRANSIT' && leg.routeId !== null);
      const reliability: Reliability = optionReliability(transitLegs.map((leg) => metrics.get(leg.routeId as string) ?? null));
      return { ...option, reliability: transitLegs.length === 0 ? withExplanation({ score: null, level: null, sampleSize: null }) : reliability };
    });
  }
}
