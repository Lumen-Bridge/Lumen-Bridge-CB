import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_version.dart';
import '../l10n.dart';
import '../release_version.dart';
import '../updater.dart';
import 'markdown_view.dart';

/// Opens the update browser: choose the kind of update, then a version.
Future<void> showUpdateChooser(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _UpdateChooser(),
  );
}

class _UpdateChooser extends StatefulWidget {
  const _UpdateChooser();

  @override
  State<_UpdateChooser> createState() => _UpdateChooserState();
}

class _UpdateChooserState extends State<_UpdateChooser> {
  UpdateKind? _filter;
  UpdateInfo? _selected;

  @override
  void initState() {
    super.initState();
    final service = context.read<UpdateService>();
    if (service.releases.isEmpty && !service.checking) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) service.checkAll();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = context.watch<UpdateService>();
    final scheme = Theme.of(context).colorScheme;
    final current =
        service.currentVersion ?? ReleaseTag.tryParse(appVersionLabel);
    final releases = service.releases
        .where((item) => _filter == null || item.version.kind == _filter)
        .toList(growable: false);
    final selected = _selected ?? service.available;

    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        L10n.t('Обновления'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        L10n.tf('Сейчас установлено: {version}', {
                          'version': current?.label ?? appVersionLabel,
                        }),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: service.checking ? null : () => service.checkAll(),
                  icon: service.checking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  tooltip: L10n.t('Проверить снова'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: Text(L10n.t('Все')),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
                for (final kind in UpdateKind.values)
                  ChoiceChip(
                    label: Text(kind.label),
                    selected: _filter == kind,
                    onSelected: (_) => setState(() => _filter = kind),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: releases.isEmpty
                  ? Center(
                      child: Text(
                        service.checking
                            ? L10n.t('Загружаю релизы…')
                            : L10n.t(
                                'Нет доступных релизов для этой платформы.',
                              ),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.separated(
                      itemCount: releases.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final info = releases[index];
                        final isCurrent =
                            current != null && info.version == current;
                        final isOlder =
                            current != null && info.version < current;
                        final isSelected = selected?.tag == info.tag;
                        return ListTile(
                          selected: isSelected,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          title: Row(
                            children: [
                              Text(
                                info.version.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (isCurrent)
                                _Pill(
                                  L10n.t('установлено'),
                                  scheme.secondaryContainer,
                                )
                              else if (isOlder)
                                _Pill(L10n.t('откат'), scheme.errorContainer),
                            ],
                          ),
                          subtitle: Text(
                            '${info.version.kindLabel} · ${info.version.areaLabel}',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          trailing: Icon(
                            isSelected
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 20,
                          ),
                          onTap: () => setState(() => _selected = info),
                        );
                      },
                    ),
            ),
            if (selected != null) ...[
              const Divider(height: 20),
              _SelectedRelease(
                info: selected,
                current: current,
                canInstall: service.canInstallHere,
                onInstall: service.installing
                    ? null
                    : () => _install(service, selected),
              ),
            ],
            if (service.error != null) ...[
              const SizedBox(height: 8),
              Text(
                service.error!,
                style: TextStyle(fontSize: 12.5, color: scheme.error),
              ),
            ],
            if (service.installing) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: service.progress <= 0 ? null : service.progress,
              ),
              const SizedBox(height: 4),
              Text(
                service.status ??
                    (service.progress > 0 && service.progress < 1
                        ? L10n.tf('Скачивание: {percent}%', {
                            'percent': (service.progress * 100)
                                .round()
                                .toString(),
                          })
                        : L10n.t('Установка…')),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _install(UpdateService service, UpdateInfo info) async {
    final current =
        service.currentVersion ?? ReleaseTag.tryParse(appVersionLabel);
    final older = current != null && info.version < current;
    if (older) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(L10n.t('Откатить версию?')),
          content: Text(
            L10n.t(
              'Android не разрешает установить более старый versionCode поверх '
              'текущего. Если системный установщик откажет, экспортируйте чаты, '
              'удалите приложение и установите выбранный APK вручную.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(L10n.t('Отмена')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(L10n.t('Попробовать')),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await service.install(info: info);
    } catch (_) {
      // The service exposes a readable error in the sheet.
    }
  }
}

class _SelectedRelease extends StatelessWidget {
  const _SelectedRelease({
    required this.info,
    required this.current,
    required this.canInstall,
    required this.onInstall,
  });

  final UpdateInfo info;
  final ReleaseTag? current;
  final bool canInstall;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final currentVersion = current;
    final isCurrent = currentVersion != null && info.version == currentVersion;
    final isOlder = currentVersion != null && info.version < currentVersion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${info.version.kindLabel} · ${info.version.areaLabel}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ),
            if (info.version.isPreRelease)
              _Pill(L10n.t('pre-release'), scheme.tertiaryContainer),
          ],
        ),
        if (info.notes.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 180),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SingleChildScrollView(child: MarkdownView(info.notes)),
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: !canInstall
              ? OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: info.htmlUrl.toString()),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(L10n.t('Ссылка на релиз скопирована')),
                      ),
                    );
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(L10n.t('Ссылка на релиз')),
                )
              : FilledButton.icon(
                  onPressed: isCurrent ? null : onInstall,
                  icon: Icon(
                    isOlder ? Icons.history_rounded : Icons.download_rounded,
                    size: 18,
                  ),
                  label: Text(
                    isCurrent
                        ? L10n.t('Эта версия установлена')
                        : isOlder
                        ? L10n.t('Скачать и попробовать откат')
                        : L10n.t('Скачать и установить'),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: info.htmlUrl.toString()),
              );
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(L10n.t('Ссылка на релиз скопирована'))),
              );
            },
            icon: const Icon(Icons.link_rounded, size: 17),
            label: Text(L10n.t('Страница релиза')),
          ),
        ),
        Text(
          L10n.t(
            'APK форка скачивается с GitHub и проверяется по SHA-256. '
            'Официальный universal APK не используется.',
          ),
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}
