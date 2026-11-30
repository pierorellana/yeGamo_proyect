import { CommutesService } from '../../src/commutes/application/commutes.service';
import { CompletedTrip, detectCommutePatterns } from '../../src/commutes/domain/commute-patterns';
import type { CommuteProfile, CommuteSuggestionRepository } from '../../src/commutes/domain/commutes.ports';
import { IdempotencyService, InMemoryIdempotencyStore } from '../../src/shared/idempotency/idempotency.service';

const HOME = { lat: -2.1700, lon: -79.9000 };
const WORK = { lat: -2.1400, lon: -79.8900 };
const NOW = new Date('2026-11-30T20:00:00Z'); // Monday 15:00 in Guayaquil (UTC-5)

/** Local Guayaquil time on a given date (UTC-5, no DST). */
function at(date: string, hhmm: string): Date {
  return new Date(date + 'T' + hhmm + ':00-05:00');
}
function trip(date: string, hhmm: string, origin = HOME, destination = WORK): CompletedTrip {
  return { origin, destination, arrivedAt: at(date, hhmm) };
}

describe('detectCommutePatterns', () => {
  it('suggests nothing for a handful of one-off trips', () => {
    expect(detectCommutePatterns([trip('2026-11-02', '08:00'), trip('2026-11-10', '08:05')], NOW)).toEqual([]);
  });

  it('detects a weekday routine and rounds the arrival to 5 minutes', () => {
    // Mondays and Tuesdays on 3 consecutive weeks
    const trips = ['2026-11-02', '2026-11-03', '2026-11-09', '2026-11-10', '2026-11-16', '2026-11-17']
      .map((date, index) => trip(date, index % 2 === 0 ? '07:58' : '08:06'));
    const [pattern] = detectCommutePatterns(trips, NOW);
    expect(pattern).toBeDefined();
    expect(pattern!.weekdays).toEqual([1, 2]);
    expect(pattern!.occurrences).toBe(6);
    expect(pattern!.targetArrival).toBe('08:00:00');
    expect(pattern!.origin.lat).toBeCloseTo(HOME.lat, 4);
  });

  it('ignores weekdays that were not repeated and trips at another time of day', () => {
    const trips = [
      trip('2026-11-02', '08:00'), trip('2026-11-09', '08:00'), trip('2026-11-16', '08:00'),
      trip('2026-11-04', '08:00'), // a single Wednesday: not a routine day
      trip('2026-11-12', '19:30'), // evening: outside the arrival tolerance
    ];
    const [pattern] = detectCommutePatterns(trips, NOW);
    expect(pattern!.weekdays).toEqual([1]);
    expect(pattern!.occurrences).toBe(3);
  });

  it('does not count several trips on the same day as a pattern', () => {
    const trips = [trip('2026-11-02', '08:00'), trip('2026-11-02', '08:10'), trip('2026-11-02', '08:20')];
    expect(detectCommutePatterns(trips, NOW)).toEqual([]);
  });

  it('keeps different trips apart and tolerates GPS jitter under 400 m', () => {
    const jitter = { lat: HOME.lat + 0.002, lon: HOME.lon }; // ~220 m
    const far = { lat: -2.2000, lon: -79.9500 };
    const trips = [
      trip('2026-11-02', '08:00'), trip('2026-11-09', '08:00', jitter), trip('2026-11-16', '08:00'),
      trip('2026-11-03', '18:00', WORK, HOME), trip('2026-11-10', '18:00', WORK, HOME), trip('2026-11-17', '18:00', WORK, HOME),
      trip('2026-11-04', '12:00', HOME, far), trip('2026-11-11', '12:00', HOME, far),
    ];
    const patterns = detectCommutePatterns(trips, NOW);
    expect(patterns).toHaveLength(2);
    expect(patterns.map((pattern) => pattern.targetArrival).sort()).toEqual(['08:00:00', '18:00:00']);
  });

  it('only looks at the last 60 days and never at the future', () => {
    const old = ['2026-08-03', '2026-08-10', '2026-08-17'].map((date) => trip(date, '08:00'));
    const future = ['2026-12-07', '2026-12-14', '2026-12-21'].map((date) => trip(date, '08:00'));
    expect(detectCommutePatterns([...old, ...future], NOW)).toEqual([]);
  });

  it('uses the Guayaquil calendar day, not UTC', () => {
    // 22:30 local on Mon/Tue/Wed is already the next day in UTC
    const trips = ['2026-11-02', '2026-11-09', '2026-11-16'].map((date) => trip(date, '22:30'));
    const [pattern] = detectCommutePatterns(trips, NOW);
    expect(pattern!.weekdays).toEqual([1]);
    expect(pattern!.targetArrival).toBe('22:30:00');
  });
});

describe('CommutesService.suggestions', () => {
  const trips = ['2026-11-02', '2026-11-09', '2026-11-16'].map((date) => trip(date, '08:00'));
  const profile = (weekdays: number[]): CommuteProfile => ({ id: 'c-1', name: 'Trabajo', origin: HOME, destination: WORK, weekdays, targetArrival: '08:00:00', enabled: true });

  function build(options: { consent?: boolean; profiles?: CommuteProfile[]; dismissed?: Array<{ origin: typeof HOME; destination: typeof HOME }> } = {}) {
    const dismissals = [...(options.dismissed ?? [])];
    const store: CommuteSuggestionRepository = {
      completedTrips: async () => trips,
      dismissed: async () => dismissals,
      dismiss: async (_user, origin, destination) => { dismissals.push({ origin, destination }); },
    };
    const commutes = { list: async () => options.profiles ?? [] } as never;
    const identity = { hasLocationConsent: async () => options.consent ?? true, requireLocationConsent: async () => undefined } as never;
    return { service: new CommutesService(commutes, store, identity, new IdempotencyService(new InMemoryIdempotencyStore())), dismissals };
  }

  it('suggests a repeated trip once the user has consented to location history', async () => {
    const [suggestion] = await build().service.suggestions('user-1', NOW);
    expect(suggestion).toMatchObject({ weekdays: [1], targetArrival: '08:00:00', occurrences: 3, windowDays: 60 });
  });

  it('infers nothing without location consent', async () => {
    expect(await build({ consent: false }).service.suggestions('user-1', NOW)).toEqual([]);
  });

  it('does not suggest what a routine already covers, but does for new weekdays', async () => {
    expect(await build({ profiles: [profile([1, 2])] }).service.suggestions('user-1', NOW)).toEqual([]);
    expect(await build({ profiles: [profile([3])] }).service.suggestions('user-1', NOW)).toHaveLength(1);
  });

  it('stops suggesting a trip after the user dismissed it, without duplicating the record', async () => {
    const { service, dismissals } = build();
    await service.dismissSuggestion('user-1', HOME, WORK);
    await service.dismissSuggestion('user-1', { lat: HOME.lat + 0.001, lon: HOME.lon }, WORK);
    expect(dismissals).toHaveLength(1);
    expect(await service.suggestions('user-1', NOW)).toEqual([]);
  });
});
