import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../colibri.dart';
import '../colibri_launcher.dart';
import '../l10n_text.dart';
import '../models.dart';

/// Opens colibri's native telemetry: engine status, tiers, experts and the
/// latest turn profile. Chat itself goes through the OpenAI-compatible API;
/// this panel only reads `/health`, `/experts`, `/profile` and `/power`.
Future<void> showColibriPanel(
  BuildContext context, {
  ServerConfig? server,
}) async {
  final state = context.read<AppState>();
  final target =
      server ??
      state.serverById(state.activeChat?.serverId) ??
      state.activeServer;
  if (target == null || !target.isColibri) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ColibriPanel(server: target),
  );
}

class _ColibriPanel extends StatefulWidget {
  const _ColibriPanel({required this.server});

  final ServerConfig server;

  @override
  State<_ColibriPanel> createState() => _ColibriPanelState();
}

class _ColibriPanelState extends State<_ColibriPanel> {
  ColibriHealth? _health;
  ColibriExperts? _experts;
  ColibriProfile? _profile;
  ColibriPower? _power;
  String? _error;
  bool _loading = false;
  bool _launching = false;
  bool _stopRequested = false;
  int _ticks = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _scanModels();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      _load(silent: true);
    });
  }

  bool get _canLaunchLocal => widget.server.hasLoopbackBase;

  void _scanModels() {
    if (!ColibriLauncher.supportsLocalLaunch || !_canLaunchLocal) return;
    final state = context.read<AppState>();
    if (!state.colibriScanningFor(widget.server)) {
      unawaited(state.scanColibriModels(widget.server));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_loading) return;
    _loading = true;
    if (!silent && mounted) setState(() => _error = null);
    final state = context.read<AppState>();
    ColibriHealth? health;
    String? error;
    try {
      health = await state.colibriHealth(widget.server);
    } catch (caught) {
      error = '$caught';
    }
    ColibriExperts? experts;
    if (health != null) {
      try {
        experts = await state.colibriExperts(widget.server);
      } catch (_) {
        // The expert map is optional; keep the previous one.
        experts = _experts;
      }
    }
    ColibriProfile? profile;
    ColibriPower? power;
    if (health != null && _ticks % 3 == 0) {
      try {
        profile = await state.colibriProfile(widget.server);
      } catch (_) {
        profile = _profile;
      }
      try {
        power = await state.colibriPower(widget.server);
      } catch (_) {
        power = _power;
      }
    }
    if (!mounted) return;
    setState(() {
      _health = health;
      _experts = experts;
      _profile = profile ?? _profile;
      _power = power ?? _power;
      _error = error;
    });
    _loading = false;
    _ticks++;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = context.watch<AppState>();
    final health = _health;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.45,
      maxChildSize: 0.97,
      builder: (context, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hub_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'colibri',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        widget.server.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _loading ? null : _load,
                  icon: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  tooltip: L10n.t('Обновить состояние'),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: L10n.t('Закрыть'),
                ),
              ],
            ),
            if (_error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontSize: 12,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            if (state.colibriSupportsLocalLaunch && _canLaunchLocal)
              _localLaunchCard(context, state)
            else if (state.colibriSupportsLocalLaunch)
              const _RemoteLaunchNote()
            else
              _LocalLaunchUnavailable(),
            if (health != null) ...[
              const SizedBox(height: 12),
              _StatusCard(health: health),
              const SizedBox(height: 12),
              _RawCard(title: 'Ресурсы', values: _resourceRows(health)),
            ],
            const SizedBox(height: 12),
            _ExpertsCard(experts: _experts),
            if (_profile != null && _profile!.turns.isNotEmpty) ...[
              const SizedBox(height: 12),
              _ProfileCard(profile: _profile!),
            ],
            if (_power != null && _power!.available) ...[
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.bolt_rounded),
                  title: const Text('Потребление'),
                  trailing: Text(
                    L10n.tf('{value} Вт', {
                      'value': _power!.watts?.toStringAsFixed(1) ?? '?',
                    }),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  ColibriLocalModel? _selectedModel(AppState state) {
    for (final model in state.colibriLocalModelsFor(widget.server)) {
      if (model.path == widget.server.colibriModel) return model;
    }
    return null;
  }

  Future<void> _launch(AppState state) async {
    final model = _selectedModel(state);
    if (model == null || _launching) return;
    _stopRequested = false;
    setState(() => _launching = true);
    try {
      final result = await state.launchColibriModel(widget.server, model);
      if (!mounted || _stopRequested) return;
      if (!result.ok) {
        setState(() => _error = result.error);
      } else {
        setState(() => _error = null);
        _ticks = 0;
        _scanModels();
        await _load();
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _stop(AppState state) async {
    _stopRequested = true;
    setState(() => _launching = true);
    try {
      await state.stopColibri(widget.server);
      if (mounted) {
        setState(() => _error = null);
        await _load();
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Widget _localLaunchCard(BuildContext context, AppState state) {
    final scheme = Theme.of(context).colorScheme;
    final models = state.colibriLocalModelsFor(widget.server);
    final selected = _selectedModel(state);
    // A server started outside this app is still running: /health is the
    // source of truth, the tracked process only lets us stop it directly.
    final running = state.isColibriRunning(widget.server) || _health != null;
    final healthChecked = _health != null || _error != null;
    final logs = state.colibriLogs(widget.server);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.play_circle_outline_rounded, size: 19),
                const SizedBox(width: 8),
                const Text(
                  'Локальный запуск',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (running)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'работает',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                IconButton(
                  onPressed: state.colibriScanningFor(widget.server) || running
                      ? null
                      : () => state.scanColibriModels(widget.server),
                  icon: state.colibriScanningFor(widget.server)
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  tooltip: L10n.t('Обновить список моделей'),
                ),
              ],
            ),
            if (!running) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey(selected?.path ?? ''),
                initialValue: selected?.path,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: L10n.t('Модель'),
                  helperText: widget.server.effectiveColibriModelsDir,
                ),
                items: [
                  for (final model in models)
                    DropdownMenuItem(
                      value: model.path,
                      child: Text(
                        model.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  for (final model in models) {
                    if (model.path == value) {
                      state.selectColibriModel(widget.server, model);
                      break;
                    }
                  }
                },
              ),
              if (state.colibriModelsErrorFor(widget.server) != null) ...[
                const SizedBox(height: 6),
                Text(
                  state.colibriModelsErrorFor(widget.server)!,
                  style: TextStyle(fontSize: 11.5, color: scheme.error),
                ),
              ],
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                if (running)
                  FilledButton.icon(
                    onPressed: _stopRequested ? null : () => _stop(state),
                    icon: _launching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.stop_rounded, size: 18),
                    label: const Text('Остановить'),
                  )
                else
                  FilledButton.icon(
                    onPressed:
                        _launching ||
                            selected == null ||
                            models.isEmpty ||
                            !healthChecked
                        ? null
                        : () => _launch(state),
                    icon: _launching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Запустить'),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    running
                        ? 'coli serve · ${widget.server.colibriBaseUrl}'
                        : L10n.tf('Будет запущен coli serve на {url}', {
                            'url': widget.server.colibriBaseUrl,
                          }),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (logs.isNotEmpty) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 6),
                title: Text(
                  L10n.tf('Лог запуска ({count})', {'count': logs.length}),
                  style: const TextStyle(fontSize: 12),
                ),
                children: [
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 180),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        logs.reversed.take(80).join('\n'),
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<MapEntry<String, String>> _resourceRows(ColibriHealth health) {
    final rows = <MapEntry<String, String>>[];
    final tiers = health.tiers;
    if (tiers != null) {
      for (final entry in tiers.entries) {
        if (entry.value is Map || entry.value is List) continue;
        rows.add(MapEntry('tier ${entry.key}', '${entry.value}'));
      }
    }
    final hw = health.hwinfo;
    if (hw != null) {
      for (final entry in hw.entries) {
        if (entry.value is Map || entry.value is List) continue;
        rows.add(MapEntry(entry.key, '${entry.value}'));
      }
    }
    final system = health.system;
    if (system != null) {
      for (final entry in system.entries) {
        if (entry.value is Map || entry.value is List) continue;
        rows.add(MapEntry('system.${entry.key}', '${entry.value}'));
      }
    }
    return rows;
  }
}

class _RemoteLaunchNote extends StatelessWidget {
  const _RemoteLaunchNote();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.cloud_outlined,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Сервер удалённый: локальный запуск доступен только для '
                'адреса 127.0.0.1. Запустите `coli serve` на компьютере с '
                'colibri.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalLaunchUnavailable extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.desktop_windows_outlined,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Локальный запуск доступен в приложении для Linux, Windows '
                'или macOS. С телефона подключитесь к уже запущенному '
                '`coli serve`.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.health});

  final ColibriHealth health;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ok = health.ok;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ok ? Colors.green : scheme.error,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  ok ? 'Движок работает' : health.status,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (health.capabilities.isNotEmpty) ...[
                  const Spacer(),
                  Text(
                    health.capabilities.join(', '),
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            for (final row in health.summary)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(
                        row.key,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.value,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            if (health.scheduler != null) ...[
              const SizedBox(height: 8),
              _KeyValueWrap(values: health.scheduler!),
            ],
          ],
        ),
      ),
    );
  }
}

class _RawCard extends StatelessWidget {
  const _RawCard({required this.title, required this.values});

  final String title;
  final List<MapEntry<String, String>> values;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                for (final row in values)
                  Text(
                    '${row.key}: ${row.value}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyValueWrap extends StatelessWidget {
  const _KeyValueWrap({required this.values});

  final Map<String, dynamic> values;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = values.entries
        .where((entry) => entry.value is! Map && entry.value is! List)
        .toList();
    if (entries.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final entry in entries)
          Text(
            '${entry.key}: ${entry.value}',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
      ],
    );
  }
}

class _ExpertsCard extends StatelessWidget {
  const _ExpertsCard({required this.experts});

  final ColibriExperts? experts;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = experts;
    final hasMap = data != null && data.hasMap;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.grid_on_rounded, size: 18),
                const SizedBox(width: 8),
                const Text(
                  'Карта экспертов',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (data != null)
                  Text(
                    '${data.rows}×${data.cols}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (!hasMap)
              Text(
                'Карта появится после первого токена MoE-модели. '
                'У плотных моделей экспертов нет.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              )
            else ...[
              AspectRatio(
                aspectRatio: data.cols / data.rows,
                child: CustomPaint(
                  painter: _ExpertMapPainter(data),
                  child: const SizedBox.expand(),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: const [
                  _Legend(color: Color(0xFF78909C), label: 'диск'),
                  _Legend(color: Color(0xFFFFB74D), label: 'RAM'),
                  _Legend(color: Color(0xFF66BB6A), label: 'VRAM'),
                  _Legend(color: Colors.white70, label: 'был активен'),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                L10n.tf(
                  'Яркость — частота маршрутизации. '
                  'Всего экспертов: {count}.',
                  {'count': data.rows * data.cols},
                ),
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}

class _ExpertMapPainter extends CustomPainter {
  _ExpertMapPainter(this.data);

  final ColibriExperts data;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.rows <= 0 || data.cols <= 0) return;
    final cellWidth = size.width / data.cols;
    final cellHeight = size.height / data.rows;
    final paint = Paint()..style = PaintingStyle.fill;
    final active = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.7);
    for (var row = 0; row < data.rows; row++) {
      for (var col = 0; col < data.cols; col++) {
        final tier = data.tierAt(row, col) ?? 0;
        final heat = (data.heatAt(row, col) ?? 0) / 63.0;
        final base = switch (tier) {
          1 => const Color(0xFFFFB74D),
          2 => const Color(0xFF66BB6A),
          _ => const Color(0xFF78909C),
        };
        paint.color = base.withValues(alpha: 0.12 + 0.85 * heat);
        final rect = Rect.fromLTWH(
          col * cellWidth,
          row * cellHeight,
          cellWidth + 0.2,
          cellHeight + 0.2,
        );
        canvas.drawRect(rect, paint);
        if (data.hitAt(row, col)) canvas.drawRect(rect, active);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ExpertMapPainter oldDelegate) =>
      oldDelegate.data != data;
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.profile});

  final ColibriProfile profile;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final turns = profile.turns.reversed.take(6).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Последние ходы',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            for (final turn in turns)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: Text(
                        turn.tokensPerSecond == null
                            ? '—'
                            : '${turn.tokensPerSecond!.toStringAsFixed(1)} tok/s',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(
                      L10n.tf('промпт {prompt} · ответ {completion}', {
                        'prompt': turn.promptTokens ?? '?',
                        'completion': turn.completionTokens ?? '?',
                      }),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
