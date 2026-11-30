import { randomUUID } from 'node:crypto';

import { Test as NestTest } from '@nestjs/testing';

import { AppModule } from '../../src/app.module';
import { PrismaUserRepository } from '../../src/identity/infrastructure/prisma-user.repository';
import type { JourneyOption } from '../../src/provider-gateway/domain/provider.types';
import { ReliabilityService } from '../../src/reliability/application/reliability.service';
import { RELIABILITY_RULES } from '../../src/reliability/domain/reliability';
import { PrismaService } from '../../src/shared/database/prisma.service';

const describeDatabase = process.env.DATABASE_URL ? describe : describe.skip;

describeDatabase('route reliability from completed journeys (PostgreSQL)', () => {
  let prisma: PrismaService;
  let reliability: ReliabilityService;
  let consentedUser: string;
  let plainUser: string;
  let routeId: string;
  let close: () => Promise<void>;
  const journeys: Array<{ userId: string; id: string }> = [];
  const firstStart = new Date(Date.now() - 7 * 86_400_000);

  /** One completed trip: a 20-minute transit leg that really took `actualMin`. */
  async function completedTrip(userId: string, weeksAgo: number, actualMin: number): Promise<string> {
    const start = new Date(Date.now() - weeksAgo * 7 * 86_400_000);
    const end = new Date(start.getTime() + actualMin * 60_000);
    const plan = await prisma.$queryRaw<Array<{ id: string }>>`
      INSERT INTO journey_plans (user_id, origin, destination, time_mode)
      VALUES (${userId}::uuid, ST_SetSRID(ST_MakePoint(-79.9, -2.17), 4326)::geography, ST_SetSRID(ST_MakePoint(-79.89, -2.14), 4326)::geography, 'LEAVE_NOW') RETURNING id`;
    const option = await prisma.$queryRaw<Array<{ id: string }>>`
      INSERT INTO journey_options (plan_id, rank, duration_min) VALUES (${plan[0]!.id}::uuid, 1, 20) RETURNING id`;
    await prisma.$executeRaw`
      INSERT INTO journey_legs (option_id, sequence, mode, route_id, duration_min) VALUES (${option[0]!.id}::uuid, 0, 'TRANSIT', ${routeId}::uuid, 20)`;
    const journey = await prisma.$queryRaw<Array<{ id: string }>>`
      INSERT INTO active_journeys (user_id, option_id, status, started_at, finished_at, actual_arrival_at)
      VALUES (${userId}::uuid, ${option[0]!.id}::uuid, 'COMPLETED', ${start}, ${end}, ${end}) RETURNING id`;
    const id = journey[0]!.id;
    await prisma.$executeRaw`INSERT INTO journey_events (active_journey_id, event_type, leg_sequence, occurred_at, source) VALUES (${id}::uuid, 'STARTED', 0, ${start}, 'USER')`;
    await prisma.$executeRaw`INSERT INTO journey_events (active_journey_id, event_type, leg_sequence, occurred_at, source) VALUES (${id}::uuid, 'FINISHED', 0, ${end}, 'USER')`;
    journeys.push({ userId, id });
    return id;
  }

  const option = (): JourneyOption => ({
    id: 'o', durationMin: 20, walkMin: 0, transfers: 0, reliability: { score: null, level: null, sampleSize: null }, dataQuality: {} as never,
    legs: [{ sequence: 0, mode: 'TRANSIT', routeId, durationMin: 20, departureAt: null, arrivalAt: null, instructions: [], fromStopId: null, toStopId: null, from: { lat: 0, lon: 0 }, to: { lat: 0, lon: 0 } } as JourneyOption['legs'][number]],
  });

  beforeAll(async () => {
    const moduleRef = await NestTest.createTestingModule({ imports: [AppModule] }).compile();
    const app = moduleRef.createNestApplication();
    await app.init();
    close = () => app.close();
    prisma = app.get(PrismaService);
    reliability = app.get(ReliabilityService);
    const users = new PrismaUserRepository(prisma);
    consentedUser = (await users.upsertPrincipal({ issuer: 'test', subject: randomUUID(), email: null, displayName: null, scopes: [] })).id;
    plainUser = (await users.upsertPrincipal({ issuer: 'test', subject: randomUUID(), email: null, displayName: null, scopes: [] })).id;
    await prisma.userPreference.upsert({ where: { userId: consentedUser }, update: { locationHistoryConsent: true }, create: { userId: consentedUser, locationHistoryConsent: true } });
    routeId = (await prisma.$queryRaw<Array<{ id: string }>>`INSERT INTO transit_routes (short_name) VALUES ('reliability-e2e') RETURNING id`)[0]!.id;
  });

  afterAll(async () => {
    for (const { userId } of journeys) await prisma.$executeRaw`DELETE FROM active_journeys WHERE user_id = ${userId}::uuid`;
    await prisma.$executeRaw`DELETE FROM journey_plans WHERE user_id IN (${consentedUser}::uuid, ${plainUser}::uuid)`;
    await prisma.$executeRaw`DELETE FROM transit_routes WHERE id = ${routeId}::uuid`; // cascades observations and metrics
    await prisma.user.deleteMany({ where: { id: { in: [consentedUser, plainUser] } } });
    await close();
  });

  it('records nothing without location-history consent', async () => {
    const id = await completedTrip(plainUser, 1, 21);
    expect(await reliability.recordCompletedJourney(plainUser, id)).toBe(0);
    expect(await prisma.$queryRaw`SELECT 1 FROM route_observations WHERE route_id = ${routeId}::uuid`).toEqual([]);
  });

  it('keeps the planner honest while evidence is thin', async () => {
    for (let week = 1; week <= 4; week += 1) await reliability.recordCompletedJourney(consentedUser, await completedTrip(consentedUser, week, 21));
    await reliability.recompute();
    const [thin] = await reliability.enrich([option()], firstStart);
    expect(thin!.reliability).toMatchObject({ score: null, level: null, sampleSize: 4 });
    expect(thin!.reliability.explanation).toContain('4 de ' + RELIABILITY_RULES.minSamples);
  });

  it('records each leg once, then measures and explains once there are enough trips', async () => {
    const extra: string[] = [];
    for (let week = 5; week <= 12; week += 1) extra.push(await completedTrip(consentedUser, week, 21));
    for (const id of extra) expect(await reliability.recordCompletedJourney(consentedUser, id)).toBe(1);
    // Idempotent: finishing/replaying the same journey never double counts.
    expect(await reliability.recordCompletedJourney(consentedUser, extra[0]!)).toBe(0);
    const count = await prisma.$queryRaw<Array<{ n: bigint }>>`SELECT count(*) AS n FROM route_observations WHERE route_id = ${routeId}::uuid`;
    expect(count[0]!.n).toBe(12n);

    expect(await reliability.recompute()).toBeGreaterThanOrEqual(1);
    const [measured] = await reliability.enrich([option()], firstStart);
    expect(measured!.reliability.sampleSize).toBe(12);
    expect(measured!.reliability.score).not.toBeNull();
    expect(measured!.reliability.score!).toBeGreaterThan(0);
    expect(measured!.reliability.score!).toBeLessThanOrEqual(100);
    expect(measured!.reliability.explanation).toContain('12 viajes parecidos');
    expect(measured!.reliability.explanation).toContain('no una probabilidad');

    // A different weekday/time has no evidence at all.
    const [elsewhere] = await reliability.enrich([option()], new Date(firstStart.getTime() + 86_400_000 + 3 * 3_600_000));
    expect(elsewhere!.reliability.score).toBeNull();
  });
});
