import 'package:pub_semver/pub_semver.dart';

/// Legacy release channels kept so older tags (`v0.1.1-r3`, `-c2`, `-W1`)
/// still parse and compare. New releases use [UpdateKind] and [UpdateArea].
enum ReleaseChannel {
  base(0, ''),
  fix(1, 'r'),
  colibri(2, 'c'),
  important(3, 'W');

  const ReleaseChannel(this.rank, this.code);

  final int rank;
  final String code;

  static ReleaseChannel? fromCode(String? code) {
    switch (code) {
      case null:
      case '':
        return ReleaseChannel.base;
      case 'r':
        return ReleaseChannel.fix;
      case 'c':
        return ReleaseChannel.colibri;
      case 'W':
      case 'w':
        return ReleaseChannel.important;
    }
    return null;
  }
}

/// The first letter of the new tag: what kind of change this release is.
enum UpdateKind {
  technical(1, 'T', 'Техническое'),
  feature(2, 'F', 'Функция'),
  prerelease(3, 'P', 'Pre-release'),
  hotfix(4, 'H', 'Hotfix'),
  security(5, 'S', 'Безопасность');

  const UpdateKind(this.rank, this.code, this.label);

  final int rank;
  final String code;
  final String label;

  static UpdateKind? fromCode(String? value) {
    final code = value?.toUpperCase();
    for (final kind in values) {
      if (kind.code == code) return kind;
    }
    return null;
  }
}

/// The second letter of the new tag: which part of the system it touches.
enum UpdateArea {
  colibri(1, 'C', 'Colibri'),
  relay(2, 'R', 'Relay'),
  plugin(3, 'L', 'LM Computer / MCP'),
  bridge(4, 'B', 'Bridge');

  const UpdateArea(this.rank, this.code, this.label);

  final int rank;
  final String code;
  final String label;

  static UpdateArea? fromCode(String? value) {
    final code = value?.toUpperCase();
    for (final area in values) {
      if (area.code == code) return area;
    }
    return null;
  }
}

/// A release tag.
///
/// New scheme: `v0.1.1-TC1` = base `0.1.1`, [UpdateKind.technical],
/// [UpdateArea.colibri], update `1`.
///
/// Old tags (`v0.1.1-r3`, `v0.1.1-c2`, `v0.1.1-W1`) still parse as legacy
/// releases. Inside one base version every new-scheme tag sorts after every
/// legacy tag, so the first new release is offered over an installed `c3`.
class ReleaseTag implements Comparable<ReleaseTag> {
  const ReleaseTag._(
    this.base, {
    this.channel,
    this.kind,
    this.area,
    required this.number,
  });

  final Version base;
  final ReleaseChannel? channel;
  final UpdateKind? kind;
  final UpdateArea? area;
  final int number;

  static final RegExp _pattern = RegExp(
    r'^[vV]?(\d+\.\d+\.\d+)(?:-([TSHPFtshpf])([CRLBcrlb])(\d+)|-([rcWw])(\d+))?(?:\+\S+)?$',
  );

  static ReleaseTag? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final base = _tryVersion(match.group(1)!);
    if (base == null) return null;

    final kind = UpdateKind.fromCode(match.group(2));
    final area = UpdateArea.fromCode(match.group(3));
    if (kind != null && area != null) {
      final number = int.tryParse(match.group(4) ?? '');
      if (number == null || number < 1) return null;
      return ReleaseTag._(base, kind: kind, area: area, number: number);
    }

    final legacy = match.group(5);
    if (legacy == null) {
      return ReleaseTag._(base, channel: ReleaseChannel.base, number: 0);
    }
    final channel = ReleaseChannel.fromCode(legacy);
    final number = int.tryParse(match.group(6) ?? '');
    if (channel == null || number == null || number < 1) return null;
    return ReleaseTag._(base, channel: channel, number: number);
  }

  bool get isNewScheme => kind != null && area != null;

  bool get isPreRelease => kind == UpdateKind.prerelease;

  String get label {
    if (isNewScheme) return '$base-${kind!.code}${area!.code}$number';
    final legacy = channel ?? ReleaseChannel.base;
    return legacy == ReleaseChannel.base
        ? base.toString()
        : '$base-${legacy.code}$number';
  }

  String get tag => 'v$label';

  String get kindLabel => kind?.label ?? 'Старая схема';

  String get areaLabel => area?.label ?? '—';

  @override
  int compareTo(ReleaseTag other) {
    final byBase = base.compareTo(other.base);
    if (byBase != 0) return byBase;

    final mine = isNewScheme;
    final theirs = other.isNewScheme;
    if (mine != theirs) return mine ? 1 : -1;

    if (mine) {
      final byKind = kind!.rank.compareTo(other.kind!.rank);
      if (byKind != 0) return byKind;
      final byArea = area!.rank.compareTo(other.area!.rank);
      if (byArea != 0) return byArea;
      return number.compareTo(other.number);
    }

    final byChannel = (channel ?? ReleaseChannel.base).rank.compareTo(
      other.channel?.rank ?? ReleaseChannel.base.rank,
    );
    if (byChannel != 0) return byChannel;
    return number.compareTo(other.number);
  }

  bool operator >(ReleaseTag other) => compareTo(other) > 0;
  bool operator >=(ReleaseTag other) => compareTo(other) >= 0;
  bool operator <(ReleaseTag other) => compareTo(other) < 0;
  bool operator <=(ReleaseTag other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseTag &&
      other.base == base &&
      other.channel == channel &&
      other.kind == kind &&
      other.area == area &&
      other.number == number;

  @override
  int get hashCode => Object.hash(base, channel, kind, area, number);

  @override
  String toString() => label;
}

Version? _tryVersion(String value) {
  try {
    return Version.parse(value);
  } catch (_) {
    return null;
  }
}
