import { randomUUID } from 'node:crypto';

import { Test as NestTest } from '@nestjs/testing';

import { AppModule } from '../../src/app.module';
import { CommutesService } from '../../src/commutes/application/commutes.service';
import { PrismaUserRepository } from '../../src/identity/infrastructure/prisma-user.repository';
import { PrismaService } from '../../src/shared/database/prisma.service';

const describeDatabase = process.env.DATABASE_URL ? describe : describe.skip;

describeDatabase('commute suggestions from completed journeys (PostgreSQL)', () => {
  let prisma: PrismaService;
  let commutes: CommutesService;
  let userId: string;
  let close: () => Promise<void>;

  const HOME = { lat: -2.17, lon: -79.9 };
  const WORK = { lat: -2.14, lon: -79.89 };

  async function completedTrip(daysAgo: number, status = 'COMPLETED'): Promise<void> {
    const arrived = new Date(Date.now() - daysAgo * 86_400_000);
    const plan = await prisma.$queryRaw<Array<{ id: string }>>`
      INSERT INTO journey_plans (user_id, origin, destination, time_mode)
      VALUES (${userId}::uuid, ST_SetSRID(ST_MakePoint(${HOME.lon}, ${HOME.lat}), 4326)::geography,
              ST_SetSRID(ST_MakePoint(${WORK.lon}, ${WORK.lat}), 4326)::geography, 'LEAVE_NOW') RETURNING id`;
    const option = await prisma.$queryRaw<Array<{ id: string }>>`
      INSERT INTO journey_options (plan_id, rank, duration_min) VALUES (${plan[0]!.id}::uuid, 1, 30) RETURNING id`;
    await prisma.$executeRaw`
      INSERT INTO active_journeys (user_id, option_id, status, started_at, finished_at, actual_arrival_at)
      VALUES (${userId}::uuid, ${option[0]!.id}::uuid, ${status}, ${arrived}, ${arrived}, ${arrived})`;
  }

  beforeAll(async () => {
    const moduleRef = await NestTest.createTestingModule({ imports: [AppModule] }).compile();
    const app = moduleRef.createNestApplication();
    await app.init();
    close = () => app.close();
    prisma = app.get(PrismaService);
    commutes = app.get(CommutesService);
    userId = (await new PrismaUserRepository(prisma).upsertPrincipal({ issuer: 'test', subject: randomUUID(), email: null, displayName: null, scopes: [] })).id;
  });

  afterAll(async () => {
    await prisma.$executeRaw`DELETE FROM active_journeys WHERE user_id = ${userId}::uuid`;
    await prisma.$executeRaw`DELETE FROM journey_plans WHERE user_id = ${userId}::uuid`;
    await prisma.user.delete({ where: { id: userId } });
    await close();
  });

  it('infers nothing without location consent, even with enough trips', async () => {
    for (const week of [1, 2, 3, 4]) await completedTrip(week * 7);
    expect(await commutes.suggestions(userId)).toEqual([]);
    await expect(commutes.dismissSuggestion(userId, HOME, WORK)).rejects.toMatchObject({ status: 403 });
  });

  it('suggests the repeated weekly trip once consent exists, ignoring unfinished journeys', async () => {
    await prisma.userPreference.upsert({ where: { userId }, update: { locationHistoryConsent: true }, create: { userId, locationHistoryConsent: true } });
    await completedTrip(10, 'CANCELLED');
    const [suggestion] = await commutes.suggestions(userId);
    expect(suggestion).toMatchObject({ occurrences: 4, windowDays: 60 });
    expect(suggestion!.weekdays).toHaveLength(1);
    expect(suggestion!.origin.lat).toBeCloseTo(HOME.lat, 4);
    expect(suggestion!.destination.lon).toBeCloseTo(WORK.lon, 4);
    // Nothing was created on the user's behalf.
    expect(await prisma.commuteProfile.count({ where: { userId } })).toBe(0);
  });

  it('remembers a dismissal once and stops offering that trip', async () => {
    await commutes.dismissSuggestion(userId, HOME, WORK);
    await commutes.dismissSuggestion(userId, HOME, WORK);
    expect(await prisma.$queryRaw<Array<{ n: bigint }>>`SELECT count(*) AS n FROM commute_suggestion_dismissals WHERE user_id = ${userId}::uuid`).toEqual([{ n: 1n }]);
    expect(await commutes.suggestions(userId)).toEqual([]);
  });
});
