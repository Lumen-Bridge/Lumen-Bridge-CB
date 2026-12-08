import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/release_version.dart';

void main() {
  test('parses the base version', () {
    final tag = ReleaseTag.tryParse('v0.1.1')!;

    expect(tag.label, '0.1.1');
    expect(tag.channel, ReleaseChannel.base);
    expect(tag.number, 0);
  });

  test('parses r, c and W suffixes', () {
    final fix = ReleaseTag.tryParse('v0.1.1-r3')!;
    final colibri = ReleaseTag.tryParse('v0.1.1-c2')!;
    final important = ReleaseTag.tryParse('v0.1.1-W1')!;

    expect(fix.label, '0.1.1-r3');
    expect(fix.channel, ReleaseChannel.fix);
    expect(fix.number, 3);
    expect(colibri.channel, ReleaseChannel.colibri);
    expect(important.channel, ReleaseChannel.important);
  });

  test('strips a build number and a leading v', () {
    expect(ReleaseTag.tryParse('0.1.1-r3+5001')!.label, '0.1.1-r3');
    expect(ReleaseTag.tryParse('V0.1.1-W2')!.label, '0.1.1-W2');
  });

  test('orders base, then channel, then update number', () {
    final base = ReleaseTag.tryParse('0.1.1')!;
    final fix = ReleaseTag.tryParse('0.1.1-r9')!;
    final colibri = ReleaseTag.tryParse('0.1.1-c1')!;
    final important = ReleaseTag.tryParse('0.1.1-W1')!;
    final nextBase = ReleaseTag.tryParse('0.1.2-r1')!;

    expect(base < fix, isTrue);
    expect(fix < colibri, isTrue);
    expect(colibri < important, isTrue);
    expect(important < nextBase, isTrue);
  });

  test('rejects malformed tags', () {
    expect(ReleaseTag.tryParse('v0.1.1-r0'), isNull);
    expect(ReleaseTag.tryParse('v0.1.1-x1'), isNull);
    expect(ReleaseTag.tryParse('v0.1'), isNull);
    expect(ReleaseTag.tryParse('0.1.1-rc1'), isNull);
  });
  test('parses the new type/area scheme', () {
    final tag = ReleaseTag.tryParse('v0.1.1-TC1')!;

    expect(tag.label, '0.1.1-TC1');
    expect(tag.kind, UpdateKind.technical);
    expect(tag.area, UpdateArea.colibri);
    expect(tag.number, 1);
    expect(tag.isNewScheme, isTrue);
    expect(tag.kindLabel, 'Техническое');
    expect(tag.areaLabel, 'Colibri');
    expect(ReleaseTag.tryParse('v0.1.1-PB7')!.isPreRelease, isTrue);
  });

  test('a new-scheme tag sorts after a legacy tag of the same base', () {
    final legacy = ReleaseTag.tryParse('0.1.1-c3')!;
    final technical = ReleaseTag.tryParse('0.1.1-TC1')!;
    final feature = ReleaseTag.tryParse('0.1.1-FB1')!;
    final next = ReleaseTag.tryParse('0.1.1-TC2')!;

    expect(legacy < technical, isTrue);
    expect(technical < next, isTrue);
    expect(technical < feature, isTrue);
    expect(feature < ReleaseTag.tryParse('0.1.2-TC1')!, isTrue);
  });

  test('rejects unknown new-scheme letters and missing numbers', () {
    expect(ReleaseTag.tryParse('v0.1.1-XC1'), isNull);
    expect(ReleaseTag.tryParse('v0.1.1-TX1'), isNull);
    expect(ReleaseTag.tryParse('v0.1.1-TC'), isNull);
    expect(ReleaseTag.tryParse('v0.1.1-TC0'), isNull);
  });
}
