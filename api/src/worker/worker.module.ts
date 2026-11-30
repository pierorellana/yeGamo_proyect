import { Module } from '@nestjs/common';

import { AlertsModule } from '../alerts/alerts.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { ReliabilityModule } from '../reliability/reliability.module';
import { ProviderGatewayModule } from '../provider-gateway/provider-gateway.module';
import { DatabaseModule } from '../shared/database/database.module';
import { JourneysModule } from '../journeys/journeys.module';
import { AlertRecheckService } from './application/alert-recheck.service';
import { WorkerScheduler } from './application/worker.scheduler';
import { DisabledNotificationDelivery, WorkerService } from './application/worker.service';
import { NOTIFICATION_DELIVERY_PORT } from './domain/worker.ports';

@Module({
  imports: [DatabaseModule, AlertsModule, NotificationsModule, ProviderGatewayModule, JourneysModule, ReliabilityModule],
  providers: [WorkerService, AlertRecheckService, WorkerScheduler, DisabledNotificationDelivery, { provide: NOTIFICATION_DELIVERY_PORT, useExisting: DisabledNotificationDelivery }],
  exports: [WorkerService],
})
export class WorkerModule {}
