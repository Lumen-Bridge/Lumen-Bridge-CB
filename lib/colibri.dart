/// Data shapes of colibri's native endpoints (`/health`, `/experts`,
/// `/profile`, `/power`).
///
/// colibri's OpenAI-compatible surface is enough for chat; these models add
/// the engine telemetry the LM Studio API never exposed.
library;

class ColibriHealth {
  const ColibriHealth({
    required this.status,
    this.arch,
    this.contextTokens,
    this.maxTokens,
    this.kvSlots,
    this.engineRestarts,
    this.continueAssistant,
    this.contextCompaction,
    this.capabilities = const [],
    this.inputModalities = const [],
    this.scheduler,
    this.tiers,
    this.hwinfo,
    this.system,
    this.image,
    this.live = const [],
    this.raw = const {},
  });

  /// `ok`, `engine_down` or `restarting`.
  final String status;
  final String? arch;
  final int? contextTokens;
  final int? maxTokens;
  final int? kvSlots;
  final int? engineRestarts;
  final bool? continueAssistant;
  final bool? contextCompaction;
  final List<String> capabilities;
  final List<String> inputModalities;
  final Map<String, dynamic>? scheduler;
  final Map<String, dynamic>? tiers;
  final Map<String, dynamic>? hwinfo;
  final Map<String, dynamic>? system;
  final Map<String, dynamic>? image;
  final List<dynamic> live;
  final Map<String, dynamic> raw;

  bool get ok => status == 'ok';

  factory ColibriHealth.fromJson(Map<String, dynamic> json) {
    List<String> strings(Object? value) => value is List
        ? value.map((item) => item.toString()).toList()
        : const [];
    Map<String, dynamic>? map(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;
    int? integer(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value');
    bool? boolean(Object? value) =>
        value is bool ? value : value == 1 || value == '1';
    return ColibriHealth(
      status: (json['status'] ?? 'unknown').toString(),
      arch: json['arch']?.toString(),
      contextTokens: integer(json['context_tokens']),
      maxTokens: integer(json['max_tokens']),
      kvSlots: integer(json['kv_slots']),
      engineRestarts: integer(json['engine_restarts']),
      continueAssistant: boolean(json['continue_assistant']),
      contextCompaction: boolean(json['context_compaction']),
      capabilities: strings(json['capabilities']),
      inputModalities: strings(json['input_modalities']),
      scheduler: map(json['scheduler']),
      tiers: map(json['tiers']),
      hwinfo: map(json['hwinfo']),
      system: map(json['system']),
      image: map(json['image']),
      live: json['live'] is List ? json['live'] as List : const [],
      raw: json,
    );
  }

  /// A few human-readable values for a compact status card.
  List<MapEntry<String, String>> get summary {
    String format(Object? value) =>
        value is double ? value.toStringAsFixed(1) : '$value';
    final rows = <MapEntry<String, String>>[
      if (arch != null && arch!.isNotEmpty) MapEntry('Движок', arch!),
      if (contextTokens != null)
        MapEntry('Контекст', '${format(contextTokens)} токенов'),
      if (kvSlots != null) MapEntry('KV-слоты', format(kvSlots)),
      if (maxTokens != null) MapEntry('Лимит ответа', format(maxTokens)),
      if (engineRestarts != null && engineRestarts! > 0)
        MapEntry('Перезапуски движка', format(engineRestarts)),
      if (inputModalities.isNotEmpty)
        MapEntry('Модальности', inputModalities.join(', ')),
    ];
    final hw = hwinfo;
    if (hw != null) {
      if (hw['cpu'] != null) {
        rows.add(MapEntry('CPU', hw['cpu'].toString()));
      }
      if (hw['gpu'] != null && hw['gpu'].toString().isNotEmpty) {
        rows.add(MapEntry('GPU', hw['gpu'].toString()));
      }
    }
    return rows;
  }
}

/// One decode step's routed experts, from `/experts?since=N`.
class ColibriExpertStep {
  const ColibriExpertStep({required this.seq, required this.indices});

  final int seq;
  final List<int> indices;
}

class ColibriExperts {
  const ColibriExperts({
    this.rows = 0,
    this.cols = 0,
    this.mapHex = '',
    this.hitsHex = '',
    this.seq = 0,
    this.liveSeq = 0,
    this.steps = const [],
    this.raw = const {},
  });

  final int rows;
  final int cols;

  /// One byte per expert, row-major: `(tier << 6) | heat`.
  final String mapHex;

  /// One bit per expert, set when routed since the previous snapshot.
  final String hitsHex;
  final int seq;
  final int liveSeq;
  final List<ColibriExpertStep> steps;
  final Map<String, dynamic> raw;

  bool get hasMap => rows > 0 && cols > 0 && mapHex.isNotEmpty;

  /// Byte for an expert, or null when the map is absent/short.
  int? byteAt(int row, int col) {
    final offset = row * cols + col;
    if (offset < 0 || (offset + 1) * 2 > mapHex.length) return null;
    return int.tryParse(
      mapHex.substring(offset * 2, offset * 2 + 2),
      radix: 16,
    );
  }

  int? tierAt(int row, int col) {
    final value = byteAt(row, col);
    return value == null ? null : value >> 6;
  }

  int? heatAt(int row, int col) {
    final value = byteAt(row, col);
    return value == null ? null : value & 0x3f;
  }

  /// Whether the expert was routed since the previous `/experts` snapshot.
  bool hitAt(int row, int col) {
    final offset = row * cols + col;
    final byteOffset = offset ~/ 8;
    if (offset < 0 || (byteOffset + 1) * 2 > hitsHex.length) return false;
    final value = int.tryParse(
      hitsHex.substring(byteOffset * 2, byteOffset * 2 + 2),
      radix: 16,
    );
    if (value == null) return false;
    // The engine sets bit `bit & 7` of each byte, LSB first.
    return (value & (1 << (offset % 8))) != 0;
  }

  String tierLabel(int tier) => switch (tier) {
    0 => 'диск',
    1 => 'RAM',
    2 => 'VRAM',
    _ => '?',
  };

  factory ColibriExperts.fromJson(Map<String, dynamic> json) {
    int integer(Object? value, [int fallback = 0]) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? fallback;
    final rawSteps = json['steps'];
    final steps = <ColibriExpertStep>[];
    if (rawSteps is List) {
      for (final raw in rawSteps) {
        if (raw is! String) continue;
        final indices = <int>[];
        for (var offset = 0; offset + 4 <= raw.length; offset += 4) {
          final value = int.tryParse(
            raw.substring(offset, offset + 4),
            radix: 16,
          );
          if (value != null) indices.add(value);
        }
        steps.add(ColibriExpertStep(seq: steps.length, indices: indices));
      }
    }
    return ColibriExperts(
      rows: integer(json['rows']),
      cols: integer(json['cols']),
      mapHex: (json['map'] ?? '').toString(),
      hitsHex: (json['hits'] ?? '').toString(),
      seq: integer(json['seq']),
      liveSeq: integer(json['live_seq']),
      steps: steps,
      raw: json,
    );
  }
}

class ColibriTurn {
  const ColibriTurn({
    required this.promptTokens,
    required this.completionTokens,
    required this.tokensPerSecond,
    this.perf = const {},
    this.raw = const {},
  });

  final int? promptTokens;
  final int? completionTokens;
  final double? tokensPerSecond;
  final Map<String, dynamic> perf;
  final Map<String, dynamic> raw;

  factory ColibriTurn.fromJson(Map<String, dynamic> json) {
    double? number(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('$value');
    int? integer(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value');
    final prompt = integer(json['prompt_tokens']);
    final completion = integer(json['completion_tokens']);
    final wall = number(json['wall_s']);
    final reported = number(json['tok_s'] ?? json['tokens_per_second']);
    final tokensPerSecond =
        reported ??
        (completion != null && wall != null && wall > 0
            ? completion / wall
            : null);
    return ColibriTurn(
      promptTokens: prompt,
      completionTokens: completion,
      tokensPerSecond: tokensPerSecond,
      perf: json['perf'] is Map
          ? Map<String, dynamic>.from(json['perf'] as Map)
          : const {},
      raw: json,
    );
  }
}

class ColibriProfile {
  const ColibriProfile({
    this.seq = 0,
    this.turns = const [],
    this.raw = const {},
  });

  final int seq;
  final List<ColibriTurn> turns;
  final Map<String, dynamic> raw;

  factory ColibriProfile.fromJson(Map<String, dynamic> json) {
    final rawTurns = json['turns'];
    final turns = <ColibriTurn>[];
    if (rawTurns is List) {
      for (final raw in rawTurns) {
        if (raw is Map) {
          turns.add(ColibriTurn.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return ColibriProfile(
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      turns: turns,
      raw: json,
    );
  }
}

class ColibriPower {
  const ColibriPower({this.available = false, this.watts, this.raw = const {}});

  final bool available;
  final double? watts;
  final Map<String, dynamic> raw;

  factory ColibriPower.fromJson(Map<String, dynamic> json) {
    final watts = json['watts'] ?? json['total_watts'] ?? json['power'];
    return ColibriPower(
      available: json['available'] != false && watts != null,
      watts: watts is num ? watts.toDouble() : double.tryParse('$watts'),
      raw: json,
    );
  }
}
