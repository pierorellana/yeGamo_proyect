import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';

import type { GeoPoint } from '../../provider-gateway/domain/provider.types';
import { PrismaService } from '../../shared/database/prisma.service';
import type { CompletedTrip } from '../domain/commute-patterns';
import type { CommuteSuggestionRepository } from '../domain/commutes.ports';

interface TripRow { originLat: number; originLon: number; destinationLat: number; destinationLon: number; arrivedAt: Date }
interface DismissedRow { originLat: number; originLon: number; destinationLat: number; destinationLon: number }

@Injectable()
export class PrismaCommuteSuggestionRepository implements CommuteSuggestionRepository {
  constructor(private readonly prisma: PrismaService) {}

  async completedTrips(userId: string, since: Date): Promise<CompletedTrip[]> {
    const rows = await this.prisma.$queryRaw<TripRow[]>(Prisma.sql`
      SELECT ST_Y(p.origin::geometry)::float8 AS "originLat", ST_X(p.origin::geometry)::float8 AS "originLon",
             ST_Y(p.destination::geometry)::float8 AS "destinationLat", ST_X(p.destination::geometry)::float8 AS "destinationLon",
             aj.actual_arrival_at AS "arrivedAt"
      FROM active_journeys aj
      JOIN journey_options o ON o.id = aj.option_id
      JOIN journey_plans p ON p.id = o.plan_id
      WHERE aj.user_id = ${userId}::uuid AND aj.status = 'COMPLETED'
        AND aj.actual_arrival_at IS NOT NULL AND aj.actual_arrival_at >= ${since}
      ORDER BY aj.actual_arrival_at`);
    return rows.map((row) => ({
      origin: { lat: Number(row.originLat), lon: Number(row.originLon) },
      destination: { lat: Number(row.destinationLat), lon: Number(row.destinationLon) },
      arrivedAt: row.arrivedAt,
    }));
  }

  async dismissed(userId: string): Promise<Array<{ origin: GeoPoint; destination: GeoPoint }>> {
    const rows = await this.prisma.$queryRaw<DismissedRow[]>(Prisma.sql`
      SELECT ST_Y(origin::geometry)::float8 AS "originLat", ST_X(origin::geometry)::float8 AS "originLon",
             ST_Y(destination::geometry)::float8 AS "destinationLat", ST_X(destination::geometry)::float8 AS "destinationLon"
      FROM commute_suggestion_dismissals WHERE user_id = ${userId}::uuid`);
    return rows.map((row) => ({
      origin: { lat: Number(row.originLat), lon: Number(row.originLon) },
      destination: { lat: Number(row.destinationLat), lon: Number(row.destinationLon) },
    }));
  }

  async dismiss(userId: string, origin: GeoPoint, destination: GeoPoint): Promise<void> {
    await this.prisma.$executeRaw(Prisma.sql`
      INSERT INTO commute_suggestion_dismissals (user_id, origin, destination)
      VALUES (${userId}::uuid, ST_SetSRID(ST_MakePoint(${origin.lon}, ${origin.lat}), 4326)::geography,
              ST_SetSRID(ST_MakePoint(${destination.lon}, ${destination.lat}), 4326)::geography)`);
  }
}
