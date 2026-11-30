# Cierre de la finalización del MVP (2026-11-17)

Estado real tras ejecutar `docs/superpowers/plans/2026-11-17-yegamo-mvp-completion-roadmap.md`
contra la solicitud de las diez fases. Decisiones: [ADR-010](../adr/ADR-010-guayaquil-transit-data-source.md),
[ADR-011](../adr/ADR-011-mvp-completion-identity-and-guest-journeys.md).

## Verificado (ejecutado en esta sesión)

| Área | Comando | Resultado |
|---|---|---|
| API unitarias/contrato | `npm test` | 16 suites · 63 pruebas OK |
| API contra PostgreSQL 18 + PostGIS 3.6 | `DATABASE_URL=… npm run test:e2e` | 8 suites · 25 pruebas OK (migraciones 0001–0011, persistencia de plan tras «reinicio», plan→start→progress→finish por HTTP real con JWT RS256 firmado localmente, migración guest, preferencias, alertas, scheduler) |
| Flutter | `flutter analyze` / `flutter test` | sin issues · 179 pruebas OK |
| Android release | `flutter build apk --release` | Compila (APK 87,7 MB). `aapt` confirma `INTERNET`/`ACCESS_NETWORK_STATE`; `apksigner` lo da por **no firmado** (sin `key.properties`, intencional). No se instaló ni se probó en un dispositivo. |

## No verificado

- Nota de build: un `GeneratedPluginRegistrant.java` regenerado con dependencias de desarrollo hizo fallar el primer build release (`integration_test` no existe en release). Se resolvió borrándolo y dejando que el build lo regenere; es un archivo generado e ignorado por git.

- `integration_test/*` (necesitan dispositivo/simulador; el arranque falló sin dispositivo). Se actualizaron al contrato nuevo pero **no se ejecutaron**.
- Dispositivo físico (Android/iOS), permisos reales en segundo plano, build iOS release.
- Login OIDC real (no hay proveedor ni credenciales).
- Entrega push (sin FCM/APNs).

## Por fase

1. **Contrato Flutter↔API** — hecho. `POST /v1/journeys/{planId}/options/{optionId}/start`; progreso solo `currentLegIndex`/`location`/`occurredAt`; `ActiveJourney` con `planId`, `legs`, `dataQuality`; respuestas que rompen el contrato se rechazan; finish/cancel devuelven 200 como documenta OpenAPI.
2. **DTOs** — hecho. Favoritos y rutinas solo se sincronizan con coordenadas válidas y ids del servidor (lo demás queda local y rotulado); rutinas con la forma `CommuteProfile`; notificaciones leen `isRead`; export de cuenta con `POST /me/data-export`. Bug real corregido: el API aceptaba `LESS_WALKING`/`FEWER_TRANSFERS` pero PostgreSQL los rechazaba (migración 0010).
3. **Persistencia** — hecho. Migración 0009; `PrismaJourneyPlanRepository`; el repositorio en memoria ya no existe en runtime.
4. **Flujo vertical** — hecho con fixture explícito (dos tramos a pie, `DEGRADED`, sin fuente autorizada). El invitado sigue el viaje localmente; con sesión se registra en el API.
5. **Identidad** — parcial. Hecho: ciclo de tokens, expiración/refresco, caída a invitado, migración guest→cuenta real (antes era un stub que no importaba nada), sincronización de consentimiento. **Falta** pantalla de login y registro de dispositivos (decisión de proveedor OIDC).
6. **Proveedor real** — investigación documentada; **no existe** fuente gratuita con horarios/ETA para Guayaquil. Única fuente real: OSM (paradas y trazados). `/journeys/plan` sin demo responde 503.
7. **Alertas** — parcial. Hecho: `POST /alerts/leave` desde «Hora de salida» (solo con hora de salida real), deduplicación, disparo único, expiración, scheduler en proceso. **Falta** entrega push/local y permisos de notificación (requiere FCM/APNs y un plugin nativo no verificable aquí).
8. **Viaje activo** — parcial. Hecho: instrucciones por tramo, progreso, recuperación tras reinicio, avance por evidencia de ubicación (fin de tramo), aviso de desvío en tramos a pie, alternativa manual. **Falta**: ETA (sin fuente), geocerca de bajada en segundo plano, seguimiento en background.
9. **Mapa** — parcial. Hecho: selección por toque, marcadores de origen/destino, tramos a pie punteados, encuadre de cámara. Los tramos en transporte **no se dibujan** (el plan no trae geometría). No hay vehículos en vivo. El renderizado nativo MapLibre no se pudo verificar visualmente.
10. **Producción** — parcial. Hecho: rate limiting (429 canónico), cabeceras de seguridad, caché offline de planes (TTL 24 h, solo sin red), scheduler con bloqueos, variables documentadas, Android release (INTERNET, firma por `key.properties`). **Falta**: analytics del funnel (no hay colector definido), métricas/observabilidad, applicationId definitivo (`com.example.*`), iOS release, pruebas en dispositivo, E2E de Flutter contra API real.

## Pendientes reales (bloqueados)

1. Elegir e integrar un proveedor OIDC (login, registro de dispositivo).
2. Fuente con horarios: solicitar GTFS/licencia a la ATM.
3. Credenciales FCM/APNs para push.
4. Colector de analytics.
5. Identificador de aplicación definitivo y firma de release.

## Actualización 2026-11-30 (pruebas en dispositivo y brechas cerradas)

**Verificado en un iPhone físico** (build profile, API real por túnel; capturas revisadas): mapa OSM real con marcadores, onboarding, permiso de ubicación, Inicio con paradas reales, búsqueda (Nominatim), Cercanos, Guardados con modal y teclado, Ajustes, pestañas. Fallos reales encontrados y corregidos:

| Fallo | Corrección |
|---|---|
| Mapa «no disponible» en todas las pantallas (el estilo de respaldo no declaraba `yegamo-routes`/`yegamo-endpoints`) | Fuentes y capas añadidas + test de regresión |
| «Fuera de cobertura» / «activa la ubicación» con permiso concedido y sin fix de GPS | Ahora es error de ubicación con reintento |
| GPS sin límite de tiempo; cada pantalla pedía su propio fix; la búsqueda esperaba al GPS | Límite 25 s, lectura compartida, caché 45 s, última posición real como respaldo, búsqueda ≤ 3 s de espera |
| Onboarding con datos inventados («En vivo», «92 %») | Etiqueta «Ejemplo ilustrativo · no son datos reales» |
| Teclado: la hoja se estiraba bajo la isla dinámica, dejaba hueco sobre el teclado, los modales aplicaban el inset dos veces y la página de fondo se encogía | Tope superior por zona segura, apoyo directo sobre el teclado, inset único, `resizeToAvoidBottomInset: false` |
| Planificador mostraba «Sin resultados» antes de buscar; un fix tardío pisaba el origen escrito | Pista «Busca un lugar» y guarda del origen |
| `DELETE /me` usaba una Idempotency-Key fija | Clave por intento |

**Brechas de la sección «faltan y no dependen de nadie» cerradas:**
- RF-003 preferencias de viaje (preferencia, caminata máxima, margen) en Ajustes, locales y sincronizadas con `PATCH /me/preferences`; el planificador parte de ellas.
- RF-021/022 `GET /v1/transit/stops/{stopId}/routes` (relaciones de ruta de OSM, bajo demanda, cacheado, siempre `DEGRADED`, sin horarios) y chips de líneas + «≈ N min a pie» en Cercanos. Verificado en vivo: «Metrovia T3 Mercado Central» → Troncal 3. Cobertura limitada a lo que OSM mapea (sobre todo Metrovía); el resto devuelve lista vacía, no inventada. El Overpass público tarda 10–34 s o responde 502 con frecuencia: configurar `OVERPASS_BASE_URLS` con un espejo.
- RF-043/044 el worker vuelve a planificar antes de avisar; un cambio ≥ 3 min se explica con hora anterior/nueva; si no puede verificar, lo dice.

**Sigue sin verificar en dispositivo:** el flujo plan → alternativas → hora de salida → viaje activo (el arnés no escribía en los campos en profile; corregido, falta ejecutarlo), las líneas por parada y las preferencias en pantalla.

**Sigue pendiente:** RF-064 (sugerir rutina por patrón), RF-080–083 (historial/fiabilidad), RF-090–092 (administración), aviso de bajada en segundo plano, geometría de tramos en bus, CI/Docker/observabilidad, y los bloqueos externos de arriba (ATM/GTFS, OIDC, FCM/APNs, analytics, bundle id).

## Actualización 2026-11-30 (RF-064 y verificación)

- **RF-064 sugerir rutina por patrón — implementado y probado en API y app.** `GET /v1/commute-suggestions` calcula al vuelo, con los viajes *completados* de los últimos 60 días y solo con consentimiento de ubicación; `POST /v1/commute-suggestions/dismissals` guarda únicamente el descarte (migración 0012). La app muestra «Parece que repites este trayecto» con «Crear rutina» (abre el editor precargado; no se guarda nada hasta «Guardar») y «Ahora no». Las reglas están en BR-025. Pruebas: unitarias del detector (zona horaria de Guayaquil, ventana, jitter de GPS, días repetidos), e2e contra PostgreSQL y pruebas de widget. No se ha visto con datos reales en el teléfono: hace falta un historial de viajes completados que hoy no existe.
- **Pruebas e2e preexistentes que fallan en esta base de desarrollo:** `test/transit/transit-repository.e2e-spec.ts` (4 casos) espera las paradas demo `0000…0003` de `db/seeds/development.sql`, que no están en la base (0 filas). No tiene relación con este cambio; queda por decidir si se reescribe sin datos demo.
- **Verificado en el iPhone (2026-11-30, 2 rondas, 0 errores de Flutter):** Ajustes → «Preferencias de viaje» (caminata máxima 12 min, margen «Ninguno», sincronizadas), pestaña Rutinas vacía sin sugerencias inventadas, y de nuevo el flujo plan → alternativas → viaje activo → consentimiento. Sin planificador (`DEMO_PROVIDER_ENABLED` ausente) la app muestra «No pudimos calcular tu viaje · PROVIDER_UNAVAILABLE» con Reintentar, que es el comportamiento honesto esperado.
- **Sigue sin verificarse en dispositivo:** la tarjeta de sugerencia de rutina (necesita viajes completados reales), el aviso de salida y el aviso de bajada (sin hora recomendada ni tramos en bus).
