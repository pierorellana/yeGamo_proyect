import { Inject, Injectable, NotFoundException } from '@nestjs/common';

import {
  TransitStopDiscoveryGatewayService,
  TransitStopDiscoveryPort,
} from '../../provider-gateway/application/transit-stop-discovery-gateway.service';
import { ProviderGatewayError } from '../../provider-gateway/domain/provider.errors';
import {
  TRANSIT_CATALOG_WRITE_PORT,
  NearbyStopsInput,
  TRANSIT_READ_PORT,
  TransitCatalogWritePort,
  TransitReadPort,
  TransitRoute,
  TransitStop,
  Departure,
  StopRoute,
} from '../domain/transit.ports';

@Injectable()
export class TransitService {
  constructor(
    @Inject(TRANSIT_READ_PORT)
    private readonly transit: TransitReadPort,
    @Inject(TransitStopDiscoveryGatewayService)
    private readonly discovery: TransitStopDiscoveryPort,
    @Inject(TRANSIT_CATALOG_WRITE_PORT)
    private readonly catalog: TransitCatalogWritePort,
  ) {}

  async nearbyStops(input: NearbyStopsInput): Promise<TransitStop[]> {
    const localStops = await this.transit.nearbyStops(input);
    if (localStops.length > 0) return localStops;

    try {
      const discovered = await this.discovery.discover(input);
      if (discovered.stops.length > 0) {
        await this.catalog.upsertDiscoveredStops(
          discovered.stops.map((stop) => ({
            ...stop,
            provider: sourceProvider(discovered.providerKey),
          })),
        );
        return this.transit.nearbyStops(input);
      }
      return localStops;
    } catch (error) {
      if (error instanceof ProviderGatewayError) return localStops;
      throw error;
    }
  }

  departures(stopId: string): Promise<Departure[]> {
    return this.transit.departures(stopId);
  }

  /**
   * Líneas que pasan por una parada (RF-021). Solo hay datos para paradas de
   * OpenStreetMap; no incluye horarios ni posiciones (eso exige otra fuente).
   */
  async routesForStop(stopId: string): Promise<StopRoutesResponse> {
    const source = await this.transit.stopSource(stopId);
    if (source === null) {
      throw new NotFoundException({
        code: 'NOT_FOUND',
        message: 'La parada solicitada no existe.',
        details: { resource: 'transit-stop', id: stopId },
      });
    }
    if (source.provider !== 'openstreetmap' || source.externalId === '') {
      return emptyRoutes(stopId);
    }
    const result = await this.discovery.routesForStop(source.externalId);
    return {
      stopId,
      routes: groupRoutes(result.routes),
      dataState: 'DEGRADED',
      source: 'openstreetmap',
      observedAt: result.observedAt,
      attribution: '© OpenStreetMap contributors',
    };
  }

  async route(routeId: string): Promise<TransitRoute> {
    const route = await this.transit.route(routeId);
    if (route === null) {
      throw new NotFoundException({
        code: 'NOT_FOUND',
        message: 'La ruta de transporte solicitada no existe.',
        details: { resource: 'transit-route', id: routeId },
      });
    }

    return route;
  }
}

function sourceProvider(providerKey: string): string {
  if (
    providerKey === 'openstreetmap-overpass' ||
    providerKey === 'openstreetmap-map'
  ) {
    return 'openstreetmap';
  }
  return providerKey;
}

export interface StopRoutesResponse {
  stopId: string;
  routes: StopRoute[];
  dataState: 'DEGRADED';
  source: string | null;
  observedAt: string | null;
  attribution: string | null;
}

function emptyRoutes(stopId: string): StopRoutesResponse {
  return {
    stopId,
    routes: [],
    dataState: 'DEGRADED',
    source: null,
    observedAt: null,
    attribution: null,
  };
}

/** Une los dos sentidos de una misma línea (mismo ref y operador). */
function groupRoutes(
  candidates: {
    externalId: string;
    ref: string | null;
    name: string | null;
    operator: string | null;
    colour: string | null;
    mode: 'BUS' | 'TROLLEYBUS';
  }[],
): StopRoute[] {
  const grouped = new Map<string, StopRoute>();
  for (const candidate of candidates) {
    const label = candidate.ref ?? candidate.name!;
    const key = `${candidate.mode}|${label}|${candidate.operator ?? ''}`;
    const existing = grouped.get(key);
    if (existing === undefined) {
      grouped.set(key, {
        externalId: candidate.externalId,
        shortName: label,
        longName: candidate.name,
        color: candidate.colour,
        mode: candidate.mode,
        operator: candidate.operator,
        directions: candidate.name === null ? [] : [candidate.name],
      });
    } else if (
      candidate.name !== null &&
      !existing.directions.includes(candidate.name)
    ) {
      existing.directions.push(candidate.name);
    }
  }
  return [...grouped.values()].sort((a, b) =>
    a.shortName.localeCompare(b.shortName, 'es', { numeric: true }),
  );
}
