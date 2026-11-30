import type { INestApplication } from '@nestjs/common';
import { Test as NestTest } from '@nestjs/testing';
import request from 'supertest';

import { configureApp } from '../../src/app.bootstrap';
import { AppModule } from '../../src/app.module';
import {
  TRANSIT_READ_PORT,
  TransitCatalogWritePort,
  TransitReadPort,
  TransitStop,
  UnavailableTransitReadPort,
} from '../../src/transit/domain/transit.ports';
import { TransitService } from '../../src/transit/application/transit.service';
import type { TransitRouteCandidate } from '../../src/provider-gateway/domain/provider.ports';

async function createApp(port?: TransitReadPort): Promise<INestApplication> {
  let builder = NestTest.createTestingModule({ imports: [AppModule] });
  if (port !== undefined) {
    builder = builder.overrideProvider(TRANSIT_READ_PORT).useValue(port);
  }

  const moduleRef = await builder.compile();
  const app = configureApp(moduleRef.createNestApplication());
  await app.init();
  return app;
}

describe('transit HTTP API', () => {
  let app: INestApplication;

  beforeAll(async () => {
    app = await createApp(new UnavailableTransitReadPort());
  });

  afterAll(async () => {
    await app.close();
  });

  it('returns 422 for invalid nearby coordinates and radius', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/stops/nearby')
      .query({ lat: '91', lon: '-79.9', radiusM: '20' })
      .expect(422);
  });

  it('propagates canonical 503 when transit is unavailable', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/stops/nearby')
      .set('X-Trace-Id', 'transit-unavailable')
      .query({ lat: '-2.17', lon: '-79.9' })
      .expect(503)
      .expect(({ body, headers }) => {
        expect(headers['x-trace-id']).toBe('transit-unavailable');
        expect(body).toMatchObject({
          code: 'PROVIDER_UNAVAILABLE',
          details: {
            capability: 'transit',
            dataState: 'UNAVAILABLE',
            retryable: true,
          },
          traceId: 'transit-unavailable',
        });
      });
  });

  it('validates stop and route UUID path parameters', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/stops/not-a-uuid/departures')
      .expect(422);

    await request(app.getHttpServer())
      .get('/v1/transit/routes/not-a-uuid')
      .expect(422);
  });

  it('propagates canonical 503 for departures and routes without a provider', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/stops/550e8400-e29b-41d4-a716-446655440001/departures')
      .expect(503)
      .expect(({ body }) => {
        expect(body).toMatchObject({
          code: 'PROVIDER_UNAVAILABLE',
          details: { capability: 'transit', dataState: 'UNAVAILABLE' },
        });
      });

    await request(app.getHttpServer())
      .get('/v1/transit/routes/550e8400-e29b-41d4-a716-446655440002')
      .expect(503);
  });
});

describe('transit canonical success and 404 mapping', () => {
  let app: INestApplication;

  beforeAll(async () => {
    const port: TransitReadPort = {
      nearbyStops: async () => [
        {
          id: '550e8400-e29b-41d4-a716-446655440001',
          name: 'Parada Centro',
          location: { lat: -2.17, lon: -79.9 },
          distanceM: 420,
          source: null,
          dataState: 'CURRENT',
        },
      ],
      departures: async () => [],
      route: async () => null,
      stopSource: async () => null,
    };
    app = await createApp(port);
  });

  afterAll(async () => {
    await app.close();
  });

  it('returns canonical nearby stops', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/stops/nearby')
      .query({ lat: '-2.17', lon: '-79.9', radiusM: '800' })
      .expect(200)
      .expect(({ body }) => {
        expect(body).toEqual([
          {
            id: '550e8400-e29b-41d4-a716-446655440001',
            name: 'Parada Centro',
            location: { lat: -2.17, lon: -79.9 },
            distanceM: 420,
            source: null,
            dataState: 'CURRENT',
          },
        ]);
      });
  });

  it('maps an unknown route to canonical 404', async () => {
    await request(app.getHttpServer())
      .get('/v1/transit/routes/550e8400-e29b-41d4-a716-446655440002')
      .expect(404)
      .expect(({ body }) => {
        expect(body).toMatchObject({
          code: 'NOT_FOUND',
          details: { resource: 'transit-route' },
          traceId: expect.any(String),
        });
      });
  });
});

describe('transit local-first discovery', () => {
  it('does not call discovery when local stops exist', async () => {
    const read: TransitReadPort = {
      nearbyStops: jest.fn(
        async (): Promise<TransitStop[]> => [
          {
            id: '550e8400-e29b-41d4-a716-446655440001',
            name: 'Parada local',
            location: { lat: -2.17, lon: -79.9 },
            distanceM: 100,
            dataState: 'DEGRADED',
            source: 'openstreetmap',
          },
        ],
      ),
      departures: async () => [],
      route: async () => null,
      stopSource: async () => null,
    };
    const discovery = { discover: jest.fn(), routesForStop: jest.fn() };
    const write: TransitCatalogWritePort = {
      upsertDiscoveredStops: jest.fn(async () => undefined),
    };
    const service = new TransitService(read, discovery, write);

    await service.nearbyStops({ lat: -2.17, lon: -79.9, radiusM: 800 });

    expect(discovery.discover).not.toHaveBeenCalled();
  });

  it('discovers, persists and reads again when local stops are empty', async () => {
    const read: TransitReadPort = {
      nearbyStops: jest
        .fn<Promise<TransitStop[]>, []>()
        .mockResolvedValueOnce([])
        .mockResolvedValueOnce([
          {
            id: '550e8400-e29b-41d4-a716-446655440002',
            name: 'Parada OSM',
            location: { lat: -2.17, lon: -79.9 },
            distanceM: 120,
            dataState: 'DEGRADED',
            source: 'openstreetmap',
          },
        ]),
      departures: async () => [],
      route: async () => null,
      stopSource: async () => null,
    };
    const discovery = {
      routesForStop: jest.fn(),
      discover: jest.fn(async () => ({
        providerKey: 'openstreetmap-overpass',
        sourceAuthorized: true,
        observedAt: '2026-10-14T12:00:00.000Z',
        stops: [
          {
            externalId: 'node:10',
            name: 'Parada OSM',
            location: { lat: -2.17, lon: -79.9 },
          },
        ],
      })),
    };
    const write: TransitCatalogWritePort = {
      upsertDiscoveredStops: jest.fn(async () => undefined),
    };
    const service = new TransitService(read, discovery, write);

    await expect(
      service.nearbyStops({ lat: -2.17, lon: -79.9, radiusM: 800 }),
    ).resolves.toHaveLength(1);
    expect(write.upsertDiscoveredStops).toHaveBeenCalledWith([
      {
        externalId: 'node:10',
        provider: 'openstreetmap',
        name: 'Parada OSM',
        location: { lat: -2.17, lon: -79.9 },
      },
    ]);
  });
});

describe('stop routes (RF-021)', () => {
  const stopId = '550e8400-e29b-41d4-a716-446655440009';
  const read = (source: { provider: string; externalId: string } | null): TransitReadPort => ({
    nearbyStops: async () => [],
    departures: async () => [],
    route: async () => null,
    stopSource: async () => source,
  });
  const discovery = (routes: TransitRouteCandidate[]) => ({
    discover: jest.fn(),
    routesForStop: jest.fn(async () => ({
      providerKey: 'openstreetmap-overpass',
      sourceAuthorized: true,
      observedAt: '2026-11-30T12:00:00.000Z',
      routes,
    })),
  });
  const write: TransitCatalogWritePort = { upsertDiscoveredStops: async () => undefined };

  it('merges both directions of a line and never invents schedules', async () => {
    const service = new TransitService(
      read({ provider: 'openstreetmap', externalId: 'node:10' }),
      discovery([
        { externalId: 'relation:1', ref: 'Troncal 1', name: 'T1 Guasmo - Río Daule', operator: 'Metrovía', colour: 'red', mode: 'BUS' },
        { externalId: 'relation:2', ref: 'Troncal 1', name: 'T1 Río Daule - Guasmo', operator: 'Metrovía', colour: 'red', mode: 'BUS' },
        { externalId: 'relation:3', ref: 'D1', name: 'D1 Centro', operator: 'Metrovía', colour: null, mode: 'BUS' },
      ]),
      write,
    );

    const result = await service.routesForStop(stopId);

    expect(result.dataState).toBe('DEGRADED');
    expect(result.source).toBe('openstreetmap');
    expect(result.attribution).toContain('OpenStreetMap');
    expect(result.routes.map((route) => route.shortName)).toEqual(['D1', 'Troncal 1']);
    expect(result.routes[1]!.directions).toEqual([
      'T1 Guasmo - Río Daule',
      'T1 Río Daule - Guasmo',
    ]);
    expect(JSON.stringify(result)).not.toMatch(/eta|departure|schedule/i);
  });

  it('returns an honest empty list for stops without an OSM reference', async () => {
    const disc = discovery([]);
    const service = new TransitService(read({ provider: 'seed', externalId: '' }), disc, write);

    const result = await service.routesForStop(stopId);

    expect(result.routes).toEqual([]);
    expect(result.source).toBeNull();
    expect(disc.routesForStop).not.toHaveBeenCalled();
  });

  it('answers 404 for an unknown stop', async () => {
    const service = new TransitService(read(null), discovery([]), write);
    await expect(service.routesForStop(stopId)).rejects.toMatchObject({
      response: { code: 'NOT_FOUND' },
    });
  });
});
