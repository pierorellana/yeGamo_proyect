import 'package:flutter/material.dart';

import '../../../shared/design_system/yg_components.dart';
import '../models/nearby_models.dart';
import 'freshness_label.dart';

String nearbyDistanceLabel(NearbyStop stop) => stop.distanceM == null
    ? 'Distancia no disponible'
    : stop.distanceM! >= 1000
    ? '${(stop.distanceM! / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
    : '${stop.distanceM!.round()} m';

String nearbyWalkLabel(NearbyStop stop) {
  final minutes = walkingMinutes(stop.distanceM);
  return minutes == null ? '' : '≈ $minutes min a pie';
}

/// Color de la línea desde el tag `colour` de OSM (nombre CSS básico o #RRGGBB).
Color? stopLineColor(String? value) {
  if (value == null) return null;
  final text = value.trim().toLowerCase();
  final hex = RegExp(r'^#([0-9a-f]{6})$').firstMatch(text);
  if (hex != null) return Color(0xFF000000 | int.parse(hex.group(1)!, radix: 16));
  return switch (text) {
    'red' => const Color(0xFFD32F2F),
    'blue' => const Color(0xFF1976D2),
    'green' => const Color(0xFF388E3C),
    'yellow' => const Color(0xFFF9A825),
    'orange' => const Color(0xFFEF6C00),
    'purple' => const Color(0xFF7B1FA2),
    'brown' => const Color(0xFF6D4C41),
    'black' => const Color(0xFF212121),
    'gray' || 'grey' => const Color(0xFF757575),
    _ => null,
  };
}

String nearbySourceLabel(NearbyStop stop) =>
    stop.source == 'openstreetmap' ? 'OpenStreetMap' : 'Fuente no especificada';

/// Tarjeta de parada (`.scard`): cabecera seleccionable y una fila de
/// llegadas. Las llegadas solo se muestran si la fuente las entrega; el
/// contrato de paradas cercanas no incluye ETA, así que se dice con claridad.
class NearbyStopCard extends StatelessWidget {
  const NearbyStopCard({
    super.key,
    required this.stop,
    required this.selected,
    required this.onTap,
    this.routes,
    this.onRetryRoutes,
  });

  final NearbyStop stop;
  final bool selected;
  final VoidCallback onTap;

  /// Líneas de la parada (RF-021); solo se muestran con la tarjeta seleccionada.
  final StopRoutesState? routes;
  final VoidCallback? onRetryRoutes;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(YgRadius.card),
        border: Border.all(
          color: selected ? YgColors.cypress : YgColors.border,
          width: selected ? 1.5 : 1,
        ),
        boxShadow: selected
            ? const [
                BoxShadow(
                  color: Color(0x0F2C3424),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ]
            : YgShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          YgPressable(
            onTap: onTap,
            semanticLabel: '${stop.name}, ${nearbyDistanceLabel(stop)}',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 12),
              child: Row(
                children: [
                  YgTile(
                    icon: YgIcons.bus,
                    tone: selected ? YgTileTone.cypress : YgTileTone.normal,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          stop.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YgText.sub.copyWith(letterSpacing: -.15),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            nearbyDistanceLabel(stop),
                            nearbyWalkLabel(stop),
                          ].where((part) => part.isNotEmpty).join(' · '),
                          style: YgText.meta,
                        ),
                        Text(
                          nearbySourceLabel(stop),
                          style: YgText.meta.copyWith(color: YgColors.text3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  const YgIcon(
                    YgIcons.chevronDerecha,
                    size: 16,
                    color: YgColors.text3,
                  ),
                ],
              ),
            ),
          ),
          if (selected)
            _StopLines(
              key: ValueKey('nearby_lines_${stop.id}'),
              state: routes,
              onRetry: onRetryRoutes,
            ),
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: YgColors.divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Llegadas no disponibles',
                        style: YgText.secondary.copyWith(
                          fontWeight: FontWeight.w600,
                          color: YgColors.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      YgFreshnessLabel(stop.dataState),
                    ],
                  ),
                ),
                Text(
                  'Sin ETA',
                  style: YgText.eta.copyWith(
                    fontSize: 15,
                    color: YgColors.text3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Leyenda de etiquetas (`.legend`).
class NearbyLegend extends StatelessWidget {
  const NearbyLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          YgEstLabel(text: 'Estimado · datos con fecha'),
          YgSchedLabel(text: 'Programado · frecuencia'),
        ],
      ),
    );
  }
}


/// Líneas de la parada: chips con el color de OSM, aviso honesto si no hay
/// datos y reintento si la consulta falló. Nunca muestra horarios.
class _StopLines extends StatelessWidget {
  const _StopLines({super.key, required this.state, required this.onRetry});

  final StopRoutesState? state;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final current = state;
    final Widget content;
    if (current == null || current.phase == StopRoutesPhase.loading) {
      content = Row(
        children: [
          const YgSpinner(size: 14, width: 2),
          const SizedBox(width: 8),
          Text('Consultando líneas…', style: YgText.meta),
        ],
      );
    } else if (current.phase == StopRoutesPhase.failed) {
      content = Row(
        children: [
          Expanded(
            child: Text(
              'No pudimos consultar las líneas ahora.',
              style: YgText.meta,
            ),
          ),
          if (onRetry != null)
            YgButton(
              key: const ValueKey('nearby_lines_retry'),
              label: 'Reintentar',
              size: YgButtonSize.sm,
              variant: YgButtonVariant.secondary,
              onPressed: onRetry,
            ),
        ],
      );
    } else if (current.lines.isEmpty) {
      content = Text(
        'OpenStreetMap no registra líneas para esta parada.',
        style: YgText.meta,
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final line in current.lines)
                _LineChip(
                  key: ValueKey('nearby_line_${line.shortName}'),
                  line: line,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Líneas según OpenStreetMap · sin horarios',
            style: YgText.meta.copyWith(color: YgColors.text3),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: YgColors.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const YgOverline('Líneas'),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }
}

class _LineChip extends StatelessWidget {
  const _LineChip({super.key, required this.line});

  final StopLine line;

  @override
  Widget build(BuildContext context) {
    final color = stopLineColor(line.color);
    return Semantics(
      label: [
        'Línea ${line.shortName}',
        if (line.directions.isNotEmpty) line.directions.join(', '),
      ].join('. '),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: YgColors.fill3,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (color != null) ...[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              line.shortName,
              style: YgText.meta.copyWith(
                fontWeight: FontWeight.w600,
                color: YgColors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
