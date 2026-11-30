import { Body, Controller, Get, HttpCode, HttpStatus, Post, Req, UseGuards } from '@nestjs/common';
import { AuthenticatedRequest, principalOf, PrincipalAuthGuard } from '../../identity/http/auth.guard';
import { CommutesService } from '../application/commutes.service';
import { CommuteSuggestionDismissalDto } from './commutes.dto';

@Controller('commute-suggestions')
@UseGuards(PrincipalAuthGuard)
export class CommuteSuggestionsController {
  constructor(private readonly commutes: CommutesService) {}

  @Get()
  list(@Req() request: AuthenticatedRequest) { return this.commutes.suggestions(principalOf(request).userId); }

  @Post('dismissals')
  @HttpCode(HttpStatus.NO_CONTENT)
  dismiss(@Req() request: AuthenticatedRequest, @Body() body: CommuteSuggestionDismissalDto): Promise<void> { return this.commutes.dismissSuggestion(principalOf(request).userId, body.origin, body.destination); }
}
