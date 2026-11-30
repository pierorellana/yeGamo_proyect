import { Module } from '@nestjs/common';

import { IdentityModule } from '../identity/identity.module';
import { DatabaseModule } from '../shared/database/database.module';
import { CommutesService } from './application/commutes.service';
import { COMMUTE_REPOSITORY, COMMUTE_SUGGESTION_REPOSITORY } from './domain/commutes.ports';
import { CommuteSuggestionsController } from './http/commute-suggestions.controller';
import { CommutesController } from './http/commutes.controller';
import { PrismaCommuteSuggestionRepository } from './infrastructure/prisma-commute-suggestions.repository';
import { PrismaCommuteRepository } from './infrastructure/prisma-commutes.repository';

@Module({
  imports: [DatabaseModule, IdentityModule],
  controllers: [CommutesController, CommuteSuggestionsController],
  providers: [PrismaCommuteRepository, { provide: COMMUTE_REPOSITORY, useExisting: PrismaCommuteRepository }, PrismaCommuteSuggestionRepository, { provide: COMMUTE_SUGGESTION_REPOSITORY, useExisting: PrismaCommuteSuggestionRepository }, CommutesService],
  exports: [CommutesService, COMMUTE_REPOSITORY],
})
export class CommutesModule {}
