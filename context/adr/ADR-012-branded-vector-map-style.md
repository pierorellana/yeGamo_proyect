# ADR-012 — Estilo de mapa propio sobre teselas vectoriales

**Estado:** aceptado (2026-11-30). Complementa ADR-009 (baseline visual «Bosque claro») y ADR-005 (honestidad de datos).

## Contexto
El mapa real usaba teselas raster del servidor público de OpenStreetMap: imposibles de personalizar (colores, etiquetas, edificios, inclinación) y con uso restringido por la política de teselas de OSM. El prototipo define un mapa en la paleta «Bosque claro», en perspectiva, con paradas y buses.

## Decisión
- El mapa se dibuja con un **estilo MapLibre propio** (`YgMapStyle.branded`) sobre **teselas vectoriales de OpenFreeMap** (esquema OpenMapTiles, datos de OpenStreetMap, sin clave). Atribución visible: «OpenFreeMap © OpenMapTiles Data from OpenStreetMap».
- Cámara inclinada 52° y edificios en 3D desde z15, como el prototipo.
- Marcadores propios (parada de bus, pines, «tú») renderizados en Flutter; ruta con borde blanco, tramos a pie punteados, trazado animado y halo del usuario que respira (se desactivan con «Reducir movimiento»).
- Respaldo: si el estilo no carga en 8 s se usa el raster de OSM; un `mapStyleUrl` configurado tiene prioridad.
- **Vehículos:** existe la capa y el icono, pero solo se dibuja una posición con `sourceAuthorized`, `observedAt` y antigüedad ≤ 60 s. Las posiciones del prototipo son simuladas y no se reproducen (ADR-005, invariante «no LIVE sin fuente y timestamp»).

## Consecuencias
- OpenFreeMap es un servicio público sin SLA. Para producción hay que alojar las teselas (o contratar un proveedor) y fijar `YgMapStyle.defaultVectorTiles`/`mapStyleUrl`; el respaldo raster solo cubre caídas puntuales.
- Más trabajo de GPU por la inclinación y los edificios 3D; verificado en un iPhone 16 con perfil profile. Un corte puntual de la conexión del arnés durante una prueba no se reprodujo.
- Colores, grosores y tamaños son una interpretación de las capturas del prototipo y pueden ajustarse sin cambiar contratos.
