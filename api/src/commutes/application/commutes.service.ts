import { Inject, Injectable, NotFoundException } from '@nestjs/common';

import { IdentityService } from '../../identity/application/identity.service';
import { IdempotencyService } from '../../shared/idempotency/idempotency.service';
import { CommutePattern, detectCommutePatterns, PATTERN_RULES, sameTrip } from '../domain/commute-patterns';
import { COMMUTE_REPOSITORY, COMMUTE_SUGGESTION_REPOSITORY, CommuteProfile, CommuteProfileInput, CommuteRepository, CommuteSuggestionRepository } from '../domain/commutes.ports';
import type { GeoPoint } from '../../provider-gateway/domain/provider.types';

@Injectable()
export class CommutesService {
  constructor(
    @Inject(COMMUTE_REPOSITORY) private readonly commutes: CommuteRepository,
    @Inject(COMMUTE_SUGGESTION_REPOSITORY) private readonly suggestionStore: CommuteSuggestionRepository,
    private readonly identity: IdentityService,
    private readonly idempotency: IdempotencyService,
  ) {}

  list(userId: string): Promise<CommuteProfile[]> { return this.commutes.list(userId); }

  async create(userId: string, input: CommuteProfileInput, key: string | undefined): Promise<CommuteProfile> {
    await this.identity.requireLocationConsent(userId);
    return this.idempotency.execute(userId, key, input, () => this.commutes.create(userId, input), 201);
  }

  async update(userId: string, id: string, input: CommuteProfileInput): Promise<CommuteProfile> {
    await this.identity.requireLocationConsent(userId);
    const result = await this.commutes.update(userId, id, input);
    if (result === null) throw this.notFound(id);
    return result;
  }

  async setEnabled(userId: string, id: string, enabled: boolean, key: string | undefined): Promise<CommuteProfile> {
    const result = await this.idempotency.execute(userId, key, { id, enabled }, () => this.commutes.setEnabled(userId, id, enabled), 200);
    if (result === null) throw this.notFound(id);
    return result;
  }

  async delete(userId: string, id: string): Promise<void> {
    if (!(await this.commutes.delete(userId, id))) throw this.notFound(id);
  }

  /**
   * RF-064: trips the user keeps repeating, offered as a routine. Nothing is created
   * here; without location consent nothing is inferred at all.
   */
  async suggestions(userId: string, now: Date = new Date()): Promise<CommuteSuggestion[]> {
    if (!(await this.identity.hasLocationConsent(userId))) return [];
    const since = new Date(now.getTime() - PATTERN_RULES.windowDays * 86_400_000);
    const [trips, profiles, dismissed] = await Promise.all([
      this.suggestionStore.completedTrips(userId, since),
      this.commutes.list(userId),
      this.suggestionStore.dismissed(userId),
    ]);
    return detectCommutePatterns(trips, now)
      .filter((pattern) => !dismissed.some((entry) => sameTrip(entry, pattern)))
      .filter((pattern) => !profiles.some((profile) => sameTrip(profile, pattern) && pattern.weekdays.every((day) => profile.weekdays.includes(day))))
      .map(toSuggestion);
  }

  async dismissSuggestion(userId: string, origin: GeoPoint, destination: GeoPoint): Promise<void> {
    await this.identity.requireLocationConsent(userId);
    const known = await this.suggestionStore.dismissed(userId);
    if (known.some((entry) => sameTrip(entry, { origin, destination }))) return;
    await this.suggestionStore.dismiss(userId, origin, destination);
  }

  existsForUser(userId: string, id: string): Promise<boolean> { return this.commutes.existsForUser(userId, id); }

  private notFound(id: string): NotFoundException { return new NotFoundException({ code: 'NOT_FOUND', message: 'La rutina no existe.', details: { resource: 'commute-profile', id } }); }
}

export interface CommuteSuggestion {
  readonly origin: GeoPoint;
  readonly destination: GeoPoint;
  readonly weekdays: readonly number[];
  readonly targetArrival: string;
  readonly occurrences: number;
  readonly windowDays: number;
  readonly lastSeenAt: string;
}

function toSuggestion(pattern: CommutePattern): CommuteSuggestion {
  return {
    origin: pattern.origin,
    destination: pattern.destination,
    weekdays: pattern.weekdays,
    targetArrival: pattern.targetArrival,
    occurrences: pattern.occurrences,
    windowDays: PATTERN_RULES.windowDays,
    lastSeenAt: pattern.lastSeenAt.toISOString(),
  };
}
