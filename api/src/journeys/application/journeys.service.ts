import { randomUUID } from 'node:crypto';

import {
  Inject,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';

import { ReliabilityService } from '../../reliability/application/reliability.service';
import type {
  DataState,
  JourneyOption,
  JourneyPlanRequest,
  TransitPlan,
} from '../../provider-gateway/domain/provider.types';
import {
  JOURNEY_PLAN_REPOSITORY,
  JOURNEY_TRANSIT_PORT,
  JourneyPlanRepository,
  JourneyTransitPort,
  JourneysUseCase,
  RequestContext,
} from '../domain/journeys.ports';

@Injectable()
export class JourneysService implements JourneysUseCase {
  constructor(
    @Inject(JOURNEY_TRANSIT_PORT)
    private readonly transit: JourneyTransitPort,
    @Inject(JOURNEY_PLAN_REPOSITORY)
    private readonly plans: JourneyPlanRepository,
    private readonly reliability: ReliabilityService,
  ) {}

  async plan(input: JourneyPlanRequest, context: RequestContext): Promise<TransitPlan> {
    void context;
    if (input.timeMode !== 'LEAVE_NOW' && (input.time === undefined || input.time === null)) {
      throw new UnprocessableEntityException({
        code: 'VALIDATION_ERROR',
        message: 'time es obligatorio cuando timeMode no es LEAVE_NOW.',
        details: {
          validationErrors: [
            {
              property: 'time',
              constraints: { requiredForScheduledPlan: 'time es obligatorio.' },
            },
          ],
        },
      });
    }

    const plan = await this.transit.plan(input);
    // RF-082/083: la fiabilidad sale de viajes reales registrados; sin evidencia queda en null con su explicación.
    const measured = await this.reliability.enrich(plan.options, input.time === undefined || input.time === null ? new Date() : new Date(input.time));
    // Provider identifiers are never exposed: every plan and option gets a fresh
    // canonical UUID so ids are unique, stable after persistence and startable.
    const ordered = {
      ...plan,
      planId: randomUUID(),
      options: orderOptions(measured, input.preference ?? 'BALANCED').map((option) => ({
        ...option,
        id: randomUUID(),
      })),
    } satisfies TransitPlan;

    await this.plans.save(ordered, input, {
      providerKey: ordered.options[0]?.dataQuality.providerDisplayName ?? 'unknown',
      expiresAt: new Date(Date.now() + PLAN_TTL_MS),
    });
    return ordered;
  }

  async get(planId: string, context: RequestContext): Promise<TransitPlan> {
    void context;
    const plan = await this.plans.get(planId);
    if (plan === null) {
      throw new NotFoundException({
        code: 'NOT_FOUND',
        message: 'El plan de viaje solicitado no existe.',
        details: { resource: 'journey-plan', id: planId },
      });
    }

    return plan;
  }
}

const PLAN_TTL_MS = 24 * 60 * 60 * 1000;

function orderOptions(
  options: JourneyOption[],
  preference: JourneyPlanRequest['preference'],
): JourneyOption[] {
  const ordered = [...options];
  ordered.sort((left, right) => {
    const comparison = compareByPreference(left, right, preference ?? 'BALANCED');
    return comparison || left.id.localeCompare(right.id);
  });
  return ordered;
}

function compareByPreference(
  left: JourneyOption,
  right: JourneyOption,
  preference: NonNullable<JourneyPlanRequest['preference']>,
): number {
  switch (preference) {
    case 'FASTEST':
      return left.durationMin - right.durationMin;
    case 'LESS_WALKING':
      return left.walkMin - right.walkMin || left.durationMin - right.durationMin;
    case 'FEWER_TRANSFERS':
      return left.transfers - right.transfers || left.durationMin - right.durationMin;
    case 'RELIABLE':
      return reliabilityScore(right) - reliabilityScore(left) || left.durationMin - right.durationMin;
    case 'BALANCED':
      return balancedScore(left) - balancedScore(right);
  }
}

function balancedScore(option: JourneyOption): number {
  return option.durationMin + option.walkMin + option.transfers * 10;
}

function reliabilityScore(option: JourneyOption): number {
  const stateBonus = dataStateScore(option.dataQuality.dataState);
  return (option.reliability.score ?? -1) * 1000 + stateBonus;
}

function dataStateScore(state: DataState): number {
  switch (state) {
    case 'CURRENT':
      return 4;
    case 'STALE':
      return 3;
    case 'DEGRADED':
      return 2;
    case 'OFFLINE_CACHE':
      return 1;
    case 'UNAVAILABLE':
      return 0;
  }
}
