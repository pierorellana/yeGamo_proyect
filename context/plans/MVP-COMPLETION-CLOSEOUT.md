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

**Sigue pendiente:** RF-090–092 (administración), aviso de bajada en segundo plano, geometría de tramos en bus, CI/Docker/observabilidad, y los bloqueos externos de arriba (ATM/GTFS, OIDC, FCM/APNs, analytics, bundle id).

## Actualización 2026-11-30 (RF-064 y verificación)

- **RF-064 sugerir rutina por patrón — implementado y probado en API y app.** `GET /v1/commute-suggestions` calcula al vuelo, con los viajes *completados* de los últimos 60 días y solo con consentimiento de ubicación; `POST /v1/commute-suggestions/dismissals` guarda únicamente el descarte (migración 0012). La app muestra «Parece que repites este trayecto» con «Crear rutina» (abre el editor precargado; no se guarda nada hasta «Guardar») y «Ahora no». Las reglas están en BR-025. Pruebas: unitarias del detector (zona horaria de Guayaquil, ventana, jitter de GPS, días repetidos), e2e contra PostgreSQL y pruebas de widget. No se ha visto con datos reales en el teléfono: hace falta un historial de viajes completados que hoy no existe.
- **Pruebas e2e de `transit-repository`:** dependían de las paradas demo de `db/seeds/development.sql` y fallaban en una base con datos reales. Ahora crean sus propios datos en un punto sin paradas reales y los borran; verificado en la base de desarrollo y en una base vacía.

## Actualización 2026-11-30 (RF-080 a RF-083 y CI)

- **RF-080–083 fiabilidad: implementado y probado, sin datos reales todavía.** Al completar un viaje con consentimiento de historial, cada tramo en transporte con ruta conocida genera una observación (esperado vs. real, medido entre eventos del viaje, una vez por viaje y tramo). Un job horario agrega por ruta, día y franja de 30 min (`route_metrics`). El índice 0–100 solo existe con 10 o más observaciones y exige evidencia en todos los tramos de la opción; si no, `score` y `level` son `null` y `reliability.explanation` explica por qué y cuántos viajes faltan. La app deja de dibujar el indicador cuando el nivel es nulo y muestra esa explicación en «Hora de salida». Reglas en BR-005. Hoy el resultado real es «evidencia insuficiente» en todas las opciones: no hay tramos en transporte con ruta conocida (depende de una fuente con horarios) y las observaciones se acumulan solo desde ahora. La fórmula y los umbrales (10 muestras, pesos 35/35/15/15) son una propuesta inicial sin calibrar con datos reales.
- **CI (`.github/workflows/ci.yml`):** higiene (sin `.env`, `node_modules`, `dist` ni `build` versionados; espacios en blanco del PR), API (PostGIS 16, migraciones + `db:verify`, typecheck, build, unitarias y e2e) y app (`flutter analyze` y `flutter test`). **No se ha ejecutado en GitHub**: se validó la sintaxis YAML y se corrió la misma secuencia de la API en local contra una base vacía (32 tablas, 101 unitarias, 33 e2e); el job de Flutter usa la versión fijada en fvm (3.47.5) y no se reprodujo en un runner.
- **Sigue sin Docker** (no hay `docker` en esta máquina para construir y probar una imagen) ni observabilidad.

## Actualización 2026-11-30 (mapa propio «Bosque claro»)

- Mapa con estilo vectorial propio sobre OpenFreeMap, cámara inclinada, marcadores y animaciones del prototipo (ADR-012). Verificado en el iPhone (capturas de Cercanos y Viaje activo): paleta, manzanas, nombres de calle, bruma del horizonte, paradas como puntos, tramo a pie punteado, «tú» con halo.
- **Sin verificar en dispositivo:** la insignia de parada al acercar a z15 o más, los edificios 3D, la animación de trazado de la ruta (solo se ve en movimiento, no en capturas) y el icono del bus, que no se dibuja porque ninguna fuente autorizada entrega posiciones en vivo.
- **Pendiente:** alojar las teselas o contratar un proveedor con SLA antes de producción.
