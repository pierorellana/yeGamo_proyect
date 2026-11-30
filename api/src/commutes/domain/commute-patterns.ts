import type { GeoPoint } from '../../provider-gateway/domain/provider.types';

/** A completed trip, reduced to what pattern detection needs. */
export interface CompletedTrip {
  readonly origin: GeoPoint;
  readonly destination: GeoPoint;
  readonly arrivedAt: Date;
}

export interface CommutePattern {
  readonly origin: GeoPoint;
  readonly destination: GeoPoint;
  /** ISO weekdays, 1 = Monday ... 7 = Sunday. */
  readonly weekdays: readonly number[];
  /** Local arrival time, HH:MM:00, rounded to 5 minutes. */
  readonly targetArrival: string;
  readonly occurrences: number;
  readonly firstSeenAt: Date;
  readonly lastSeenAt: Date;
}

/** Documented in context/specs/02_BUSINESS_RULES.md (BR-025). */
export const PATTERN_RULES = {
  windowDays: 60,
  /** Two trips are "the same trip" when both ends are this close (metres). */
  sameTripRadiusM: 400,
  minOccurrences: 3,
  /** A weekday only counts after it was repeated on this many distinct dates. */
  minDatesPerWeekday: 2,
  /** Arrival times must agree within this many minutes of the median. */
  arrivalToleranceMin: 30,
  timeZone: 'America/Guayaquil',
} as const;

export function distanceM(a: GeoPoint, b: GeoPoint): number {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad;
  const dLon = (b.lon - a.lon) * rad;
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function sameTrip(
  a: { origin: GeoPoint; destination: GeoPoint },
  b: { origin: GeoPoint; destination: GeoPoint },
): boolean {
  return (
    distanceM(a.origin, b.origin) <= PATTERN_RULES.sameTripRadiusM &&
    distanceM(a.destination, b.destination) <= PATTERN_RULES.sameTripRadiusM
  );
}

interface LocalTrip extends CompletedTrip {
  readonly date: string;
  readonly weekday: number;
  readonly minutes: number;
}

/**
 * Finds trips repeated often enough to propose a routine. Pure: no I/O, no clock.
 * It only ever proposes; creating the routine needs the user's confirmation.
 */
export function detectCommutePatterns(
  trips: readonly CompletedTrip[],
  now: Date,
): CommutePattern[] {
  const since = now.getTime() - PATTERN_RULES.windowDays * 86_400_000;
  const local = trips
    .filter((trip) => trip.arrivedAt.getTime() >= since && trip.arrivedAt <= now)
    .map(toLocalTrip);

  const clusters: LocalTrip[][] = [];
  for (const trip of local) {
    const cluster = clusters.find((members) => sameTrip(members[0]!, trip));
    if (cluster === undefined) clusters.push([trip]);
    else cluster.push(trip);
  }

  const patterns: CommutePattern[] = [];
  for (const cluster of clusters) {
    const pattern = patternOf(cluster);
    if (pattern !== null) patterns.push(pattern);
  }
  return patterns.sort(
    (a, b) => b.occurrences - a.occurrences || b.lastSeenAt.getTime() - a.lastSeenAt.getTime(),
  );
}

function patternOf(cluster: LocalTrip[]): CommutePattern | null {
  const centre = median(cluster.map((trip) => trip.minutes));
  const onTime = cluster.filter(
    (trip) => Math.abs(trip.minutes - centre) <= PATTERN_RULES.arrivalToleranceMin,
  );

  const datesByWeekday = new Map<number, Set<string>>();
  for (const trip of onTime) {
    const dates = datesByWeekday.get(trip.weekday) ?? new Set<string>();
    dates.add(trip.date);
    datesByWeekday.set(trip.weekday, dates);
  }
  const weekdays = [...datesByWeekday.entries()]
    .filter(([, dates]) => dates.size >= PATTERN_RULES.minDatesPerWeekday)
    .map(([weekday]) => weekday)
    .sort((a, b) => a - b);
  if (weekdays.length === 0) return null;

  const counted = onTime.filter((trip) => weekdays.includes(trip.weekday));
  const distinctDates = new Set(counted.map((trip) => trip.date)).size;
  if (distinctDates < PATTERN_RULES.minOccurrences) return null;

  const times = counted.map((trip) => trip.arrivedAt.getTime());
  return {
    origin: { lat: median(counted.map((t) => t.origin.lat)), lon: median(counted.map((t) => t.origin.lon)) },
    destination: { lat: median(counted.map((t) => t.destination.lat)), lon: median(counted.map((t) => t.destination.lon)) },
    weekdays,
    targetArrival: toTime(median(counted.map((trip) => trip.minutes))),
    occurrences: distinctDates,
    firstSeenAt: new Date(Math.min(...times)),
    lastSeenAt: new Date(Math.max(...times)),
  };
}

function toLocalTrip(trip: CompletedTrip): LocalTrip {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: PATTERN_RULES.timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
    weekday: 'short',
  }).formatToParts(trip.arrivedAt);
  const get = (type: string) => parts.find((part) => part.type === type)?.value ?? '';
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return {
    ...trip,
    date: get('year') + '-' + get('month') + '-' + get('day'),
    weekday: weekdays.indexOf(get('weekday')) + 1,
    minutes: Number(get('hour')) * 60 + Number(get('minute')),
  };
}

function median(values: readonly number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1
    ? sorted[middle]!
    : (sorted[middle - 1]! + sorted[middle]!) / 2;
}

function toTime(minutes: number): string {
  const rounded = Math.round(minutes / 5) * 5;
  const wrapped = ((rounded % 1440) + 1440) % 1440;
  const hh = String(Math.floor(wrapped / 60)).padStart(2, '0');
  const mm = String(wrapped % 60).padStart(2, '0');
  return hh + ':' + mm + ':00';
}
