import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';

import { PrismaService } from '../../shared/database/prisma.service';
import type { RouteMetric, TimeWindow } from '../domain/reliability';
import { RELIABILITY_RULES } from '../domain/reliability';

export interface ObservationRow {
  readonly routeId: string;
  readonly directionId: string;
  readonly observedAt: Date;
  readonly expectedSec: number | null;
  readonly actualSec: number;
}

export interface StoredMetric extends RouteMetric {
  readonly routeId: string;
}

@Injectable()
export class PrismaReliabilityRepository {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * RF-080. Turns the transit legs of a COMPLETED journey into observations, using the
   * time the user moved on from each leg. Idempotent per journey and leg.
   */
  async recordJourney(userId: string, journeyId: string): Promise<number> {
    return this.prisma.$executeRaw(Prisma.sql`
      INSERT INTO route_observations (route_id, direction_id, observed_at, expected_duration_sec, actual_duration_sec, source, metadata)
      SELECT t.route_id, '0', t.start_at, t.expected_sec, t.actual_sec, 'USER_JOURNEY',
             jsonb_build_object('activeJourneyId', t.journey_id::text, 'legSequence', t.sequence, 'method', 'leg_events')
      FROM (
        SELECT aj.id AS journey_id, l.sequence, l.route_id, l.duration_min * 60 AS expected_sec, s.start_at,
               EXTRACT(EPOCH FROM (e.end_at - s.start_at))::int AS actual_sec
        FROM active_journeys aj
        JOIN journey_legs l ON l.option_id = aj.option_id AND l.mode = 'TRANSIT' AND l.route_id IS NOT NULL
        CROSS JOIN LATERAL (
          SELECT min(ev.occurred_at) AS start_at FROM journey_events ev
          WHERE ev.active_journey_id = aj.id AND ev.event_type IN ('STARTED', 'LEG_CHANGED') AND ev.leg_sequence = l.sequence
        ) s
        CROSS JOIN LATERAL (
          SELECT min(ev.occurred_at) AS end_at FROM journey_events ev
          WHERE ev.active_journey_id = aj.id AND ev.occurred_at > s.start_at
            AND ((ev.event_type = 'LEG_CHANGED' AND ev.leg_sequence > l.sequence) OR ev.event_type = 'FINISHED')
        ) e
        WHERE aj.id = ${journeyId}::uuid AND aj.user_id = ${userId}::uuid AND aj.status = 'COMPLETED'
          AND s.start_at IS NOT NULL AND e.end_at IS NOT NULL
      ) t
      WHERE t.actual_sec BETWEEN ${RELIABILITY_RULES.minLegSec} AND ${RELIABILITY_RULES.maxLegSec}
        AND NOT EXISTS (
          SELECT 1 FROM route_observations o
          WHERE o.source = 'USER_JOURNEY' AND o.metadata->>'activeJourneyId' = t.journey_id::text
            AND (o.metadata->>'legSequence')::int = t.sequence
        )`);
  }

  async observationsSince(since: Date): Promise<ObservationRow[]> {
    return this.prisma.$queryRaw<ObservationRow[]>(Prisma.sql`
      SELECT route_id AS "routeId", direction_id AS "directionId", observed_at AS "observedAt",
             expected_duration_sec AS "expectedSec", actual_duration_sec AS "actualSec"
      FROM route_observations
      WHERE route_id IS NOT NULL AND actual_duration_sec IS NOT NULL AND observed_at >= ${since}`);
  }

  async upsertMetric(routeId: string, directionId: string, window: TimeWindow, metric: RouteMetric, computedAt: Date, validUntil: Date): Promise<void> {
    await this.prisma.$executeRaw(Prisma.sql`
      INSERT INTO route_metrics (route_id, direction_id, day_of_week, time_bucket, sample_size, median_duration_sec, p50_duration_sec, p90_duration_sec, dispersion_sec, yegamo_score, computed_at, valid_until)
      VALUES (${routeId}::uuid, ${directionId}, ${window.dayOfWeek}::smallint, ${window.bucket}::time, ${metric.sampleSize}, ${metric.medianSec}, ${metric.p50Sec}, ${metric.p90Sec}, ${metric.dispersionSec}, ${metric.score}, ${computedAt}, ${validUntil})
      ON CONFLICT (route_id, direction_id, day_of_week, time_bucket) DO UPDATE SET
        sample_size = EXCLUDED.sample_size, median_duration_sec = EXCLUDED.median_duration_sec,
        p50_duration_sec = EXCLUDED.p50_duration_sec, p90_duration_sec = EXCLUDED.p90_duration_sec,
        dispersion_sec = EXCLUDED.dispersion_sec, yegamo_score = EXCLUDED.yegamo_score,
        computed_at = EXCLUDED.computed_at, valid_until = EXCLUDED.valid_until`);
  }

  /** Metrics that were not recomputed this round (their observations aged out) must not linger. */
  async expireOlderThan(computedAt: Date): Promise<number> {
    return this.prisma.$executeRaw(Prisma.sql`DELETE FROM route_metrics WHERE computed_at < ${computedAt}`);
  }

  async metricsFor(routeIds: readonly string[], window: TimeWindow, now: Date): Promise<StoredMetric[]> {
    if (routeIds.length === 0) return [];
    const rows = await this.prisma.$queryRaw<Array<{ routeId: string; sampleSize: number; medianSec: number | null; p50Sec: number | null; p90Sec: number | null; dispersionSec: number | null; score: number | null }>>(Prisma.sql`
      SELECT route_id AS "routeId", sample_size AS "sampleSize", median_duration_sec AS "medianSec", p50_duration_sec AS "p50Sec",
             p90_duration_sec AS "p90Sec", dispersion_sec AS "dispersionSec", yegamo_score AS score
      FROM route_metrics
      WHERE route_id IN (${Prisma.join(routeIds.map((id) => Prisma.sql`${id}::uuid`))})
        AND direction_id = '0' AND day_of_week = ${window.dayOfWeek}::smallint AND time_bucket = ${window.bucket}::time
        AND (valid_until IS NULL OR valid_until > ${now})`);
    return rows.map((row) => ({ routeId: row.routeId, sampleSize: row.sampleSize, medianSec: row.medianSec ?? 0, p50Sec: row.p50Sec ?? 0, p90Sec: row.p90Sec ?? 0, dispersionSec: row.dispersionSec ?? 0, score: row.score }));
  }
}
