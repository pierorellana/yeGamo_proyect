import { Module } from '@nestjs/common';

import { IdentityModule } from '../identity/identity.module';
import { DatabaseModule } from '../shared/database/database.module';
import { ReliabilityService } from './application/reliability.service';
import { PrismaReliabilityRepository } from './infrastructure/prisma-reliability.repository';

@Module({
  imports: [DatabaseModule, IdentityModule],
  providers: [PrismaReliabilityRepository, ReliabilityService],
  exports: [ReliabilityService],
})
export class ReliabilityModule {}
