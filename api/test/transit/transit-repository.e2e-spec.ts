import { randomUUID } from 'node:crypto';

import { PrismaService } from '../../src/shared/database/prisma.service';
import { PrismaTransitReadRepository } from '../../src/transit/infrastructure/prisma-transit.repository';

const describeDatabase = process.env.DATABASE_URL ? describe : describe.skip;

/**
 * The catalog is checked against fixtures the test creates itself, in the middle of
 * the Amazon where no real stop exists, so it neither depends on seed data nor
 * leaves rows behind.
 */
describeDatabase('Prisma transit catalog repository', () => {
  let prisma: PrismaService;
  let repository: PrismaTransitReadRepository;
  const agencyId = randomUUID();
  const routeId = randomUUID();
  const originStopId = randomUUID();
  const farStopId = randomUUID();
  const origin = { lat: 0.5, lon: -70.0 };

  beforeAll(async () => {
    prisma = new PrismaService();
    repository = new PrismaTransitReadRepository(prisma);
    await prisma.$executeRaw`INSERT INTO transit_agencies (id, name, timezone, is_demo) VALUES (${agencyId}::uuid, 'e2e fixture agency', 'America/Guayaquil', true)`;
    await prisma.$executeRaw`INSERT INTO transit_routes (id, agency_id, short_name, long_name, route_type) VALUES (${routeId}::uuid, ${agencyId}::uuid, 'E2E-1', 'Fixture route only', 'BUS')`;
    await prisma.$executeRaw`
      INSERT INTO transit_stops (id, agency_id, name, code, location) VALUES
        (${originStopId}::uuid, ${agencyId}::uuid, 'Fixture origin stop', 'E2E-A', ST_SetSRID(ST_MakePoint(${origin.lon}, ${origin.lat}), 4326)::geography),
        (${farStopId}::uuid, ${agencyId}::uuid, 'Fixture far stop', 'E2E-B', ST_SetSRID(ST_MakePoint(${origin.lon + 0.01}, ${origin.lat + 0.01}), 4326)::geography)`;
    await prisma.$executeRaw`INSERT INTO route_stops (route_id, stop_id, direction_id, stop_sequence) VALUES (${routeId}::uuid, ${originStopId}::uuid, '0', 0), (${routeId}::uuid, ${farStopId}::uuid, '0', 1)`;
  });

  afterAll(async () => {
    await prisma.$executeRaw`DELETE FROM provider_references WHERE entity_type = 'STOP' AND entity_id IN (SELECT id FROM transit_stops WHERE agency_id = ${agencyId}::uuid)`;
    await prisma.$executeRaw`DELETE FROM route_stops WHERE route_id = ${routeId}::uuid`;
    await prisma.$executeRaw`DELETE FROM transit_stops WHERE agency_id = ${agencyId}::uuid`;
    await prisma.$executeRaw`DELETE FROM transit_routes WHERE id = ${routeId}::uuid`;
    await prisma.$executeRaw`DELETE FROM transit_agencies WHERE id = ${agencyId}::uuid`;
    await prisma.$disconnect();
  });

  it('returns active stops ordered by PostGIS distance', async () => {
    const stops = await repository.nearbyStops({ lat: origin.lat - 0.0005, lon: origin.lon, radiusM: 3000 });

    expect(stops).toHaveLength(2);
    expect(stops[0]).toMatchObject({
      id: originStopId,
      name: 'Fixture origin stop',
      dataState: 'DEGRADED',
      source: null,
      location: origin,
    });
    expect(stops[0]?.distanceM).toBeGreaterThan(0);
    expect(stops[1]?.distanceM).toBeGreaterThan(stops[0]?.distanceM ?? -1);
  });

  it('does not return the farther stop outside a narrow radius', async () => {
    const stops = await repository.nearbyStops({ ...origin, radiusM: 50 });
    expect(stops.map((stop) => stop.id)).toEqual([originStopId]);
  });

  it('maps the route and agency without provider DTOs', async () => {
    await expect(repository.route(routeId)).resolves.toEqual({
      id: routeId,
      shortName: 'E2E-1',
      longName: 'Fixture route only',
      agency: { id: agencyId, name: 'e2e fixture agency', url: null, timezone: 'America/Guayaquil' },
      color: null,
      dataState: 'DEGRADED',
    });
  });

  it('does not invent departures when no timetable is stored', async () => {
    await expect(repository.departures(originStopId)).resolves.toEqual([]);
  });

  it('reports the provider reference of a stop, and null for unknown stops', async () => {
    const externalId = `node:${Date.now()}`;
    await repository.upsertDiscoveredStops([
      { externalId, provider: 'openstreetmap', name: 'Parada de prueba stopSource', location: { lat: 0.6, lon: -70.1 } },
    ]);
    const found = (await repository.nearbyStops({ lat: 0.6, lon: -70.1, radiusM: 30 })).find((candidate) => candidate.name === 'Parada de prueba stopSource');
    expect(found).toBeDefined();
    // upsertDiscoveredStops creates this stop outside the fixture agency: clean it up here.
    afterAllCleanup.push(found!.id);

    await expect(repository.stopSource(found!.id)).resolves.toEqual({ provider: 'openstreetmap', externalId });
    await expect(repository.stopSource(randomUUID())).resolves.toBeNull();
    // A stop that exists but has no external reference.
    await expect(repository.stopSource(originStopId)).resolves.toEqual({ provider: '', externalId: '' });
  });

  const afterAllCleanup: string[] = [];
  afterAll(async () => {
    const client = new PrismaService();
    try {
      for (const id of afterAllCleanup) {
        await client.$executeRaw`DELETE FROM provider_references WHERE entity_type = 'STOP' AND entity_id = ${id}::uuid`;
        await client.$executeRaw`DELETE FROM transit_stops WHERE id = ${id}::uuid`;
      }
    } finally {
      await client.$disconnect();
    }
  });
});
