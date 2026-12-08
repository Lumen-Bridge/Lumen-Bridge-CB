import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/release_version.dart';
import 'package:lm_chat/updater.dart';

const _hash =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _tag = 'v0.1.1-r3';

ReleaseTag _current(String value) => ReleaseTag.tryParse(value)!;

Map<String, dynamic> _release({
  String tag = _tag,
  String? digest = 'sha256:$_hash',
  String body = '',
  List<Map<String, dynamic>>? assets,
}) => {
  'tag_name': tag,
  'body': body,
  'html_url': 'https://github.com/creator-mine/lm-chat/releases/tag/$tag',
  'assets':
      assets ??
      [
        {
          'name': 'lm-chat-universal.apk',
          'browser_download_url':
              'https://github.com/creator-mine/lm-chat/releases/download/$tag/lm-chat-universal.apk',
          'size': 122,
          'digest': digest,
        },
        {
          'name': 'lm-chat-fork-0.1.1-r3.apk',
          'browser_download_url':
              'https://github.com/creator-mine/lm-chat/releases/download/$tag/lm-chat-fork-0.1.1-r3.apk',
          'size': 123,
          'digest': digest,
        },
        {
          'name': 'lm-chat-setup-0.1.1-r3.exe',
          'browser_download_url':
              'https://github.com/creator-mine/lm-chat/releases/download/$tag/lm-chat-setup-0.1.1-r3.exe',
          'size': 456,
          'digest': digest,
        },
        {
          'name': 'lm-chat-0.1.1-r3-linux-x64.tar.gz',
          'browser_download_url':
              'https://github.com/creator-mine/lm-chat/releases/download/$tag/lm-chat-0.1.1-r3-linux-x64.tar.gz',
          'size': 789,
          'digest': digest,
        },
      ],
};

void main() {
  test('Android selects the fork APK and parses the digest', () {
    final info = UpdateService.parseRelease(
      _release(),
      platform: 'android',
      currentVersion: _current('0.1.1-r2'),
    );

    expect(info, isNotNull);
    expect(info!.assetName, 'lm-chat-fork-0.1.1-r3.apk');
    expect(info.version.toString(), '0.1.1-r3');
    expect(info.version.channel, ReleaseChannel.fix);
    expect(info.version.number, 3);
    expect(info.sha256, _hash);
    expect(info.assetSize, 123);
  });

  test('Windows selects the setup installer', () {
    final info = UpdateService.parseRelease(
      _release(),
      platform: 'windows',
      currentVersion: _current('0.1.1-r2'),
    );

    expect(info, isNotNull);
    expect(info!.assetName, 'lm-chat-setup-0.1.1-r3.exe');
  });

  test('Linux selects the portable archive', () {
    final info = UpdateService.parseRelease(
      _release(),
      platform: 'linux',
      currentVersion: _current('0.1.1-r2'),
    );

    expect(info, isNotNull);
    expect(info!.assetName, 'lm-chat-0.1.1-r3-linux-x64.tar.gz');
  });

  test('Lumen Bridge asset names are accepted on every platform', () {
    const tag = 'v2.5.0-FC4';
    final assets = [
      {
        'name': 'lumen-bridge-2.5.0-FC4.apk',
        'browser_download_url':
            'https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/download/$tag/lumen-bridge-2.5.0-FC4.apk',
        'size': 123,
        'digest': 'sha256:$_hash',
      },
      {
        'name': 'lumen-bridge-setup-2.5.0-FC4.exe',
        'browser_download_url':
            'https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/download/$tag/lumen-bridge-setup-2.5.0-FC4.exe',
        'size': 456,
        'digest': 'sha256:$_hash',
      },
      {
        'name': 'lumen-bridge-2.5.0-FC4-linux-x64.tar.gz',
        'browser_download_url':
            'https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases/download/$tag/lumen-bridge-2.5.0-FC4-linux-x64.tar.gz',
        'size': 789,
        'digest': 'sha256:$_hash',
      },
    ];
    final release = _release(tag: tag, assets: assets);
    for (final expected in {
      'android': 'lumen-bridge-2.5.0-FC4.apk',
      'windows': 'lumen-bridge-setup-2.5.0-FC4.exe',
      'linux': 'lumen-bridge-2.5.0-FC4-linux-x64.tar.gz',
    }.entries) {
      final info = UpdateService.parseRelease(
        release,
        platform: expected.key,
        currentVersion: _current('2.5.0-FC3'),
      );
      expect(info, isNotNull, reason: expected.key);
      expect(info!.assetName, expected.value, reason: expected.key);
    }
  });

  test('an equal or older release is not offered', () {
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-r3'),
        platform: 'android',
        currentVersion: _current('0.1.1-r3'),
      ),
      isNull,
    );
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-r2'),
        platform: 'android',
        currentVersion: _current('0.1.1-r3'),
      ),
      isNull,
    );
  });

  test('channel priority is r < c < W inside one base version', () {
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-c1'),
        platform: 'android',
        currentVersion: _current('0.1.1-r3'),
      ),
      isNotNull,
    );
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-W1'),
        platform: 'android',
        currentVersion: _current('0.1.1-c9'),
      ),
      isNotNull,
    );
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-r9'),
        platform: 'android',
        currentVersion: _current('0.1.1-c1'),
      ),
      isNull,
    );
  });

  test('a newer base version wins over a critical fix', () {
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.2-r1'),
        platform: 'android',
        currentVersion: _current('0.1.1-W99'),
      ),
      isNotNull,
    );
    expect(
      UpdateService.parseRelease(
        _release(tag: 'v0.1.1-W99'),
        platform: 'android',
        currentVersion: _current('0.1.2-r1'),
      ),
      isNull,
    );
  });

  test('release notes are used when GitHub has no asset digest', () {
    final info = UpdateService.parseRelease(
      _release(
        digest: null,
        body: 'SHA-256\n$_hash  lm-chat-fork-0.1.1-r3.apk',
      ),
      platform: 'android',
      currentVersion: _current('0.1.1-r2'),
    );

    expect(info, isNotNull);
    expect(info!.sha256, _hash);
  });

  test('a release without a required asset reports a readable error', () {
    expect(
      () => UpdateService.parseRelease(
        _release(assets: const []),
        platform: 'android',
        currentVersion: _current('0.1.1-r2'),
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('a release with an unexpected asset name is rejected', () {
    final assets = [
      {
        'name': 'lm-chat-setup-evil.exe',
        'browser_download_url': 'https://github.com/creator-mine/lm-chat/releases/download/v0.1.2-r1/lm-chat-setup-evil.exe',
        'size': 456,
        'digest': 'sha256:$_hash',
      },
    ];
    expect(
      () => UpdateService.parseRelease(
        _release(assets: assets),
        platform: 'windows',
        currentVersion: _current('0.1.1-r2'),
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('an oversized update asset is rejected', () {
    final assets = [
      {
        'name': 'lm-chat-fork-0.1.1-r3.apk',
        'browser_download_url': 'https://github.com/creator-mine/lm-chat/releases/download/v0.1.2-r1/lm-chat-fork-0.1.1-r3.apk',
        'size': UpdateService.maxAssetBytes + 1,
        'digest': 'sha256:$_hash',
      },
    ];
    expect(
      () => UpdateService.parseRelease(
        _release(assets: assets),
        platform: 'android',
        currentVersion: _current('0.1.1-r2'),
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('a non-GitHub download URL is rejected', () {
    final assets = [
      {
        'name': 'lm-chat-fork-0.1.1-r3.apk',
        'browser_download_url':
            'https://evil.example/lm-chat-fork-0.1.1-r3.apk',
        'size': 123,
        'digest': 'sha256:$_hash',
      },
    ];
    expect(
      () => UpdateService.parseRelease(
        _release(assets: assets),
        platform: 'android',
        currentVersion: _current('0.1.1-r2'),
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('update preferences survive a json round trip', () {
    final data = AppData(
      autoCheckUpdates: false,
      skippedUpdateTag: _tag,
      lastUpdateCheck: DateTime.utc(2026, 11, 12, 12, 0),
    );

    final restored = AppData.fromJson(data.toJson());

    expect(restored.autoCheckUpdates, isFalse);
    expect(restored.skippedUpdateTag, _tag);
    expect(restored.lastUpdateCheck, DateTime.utc(2026, 11, 12, 12, 0));
    expect(restored.schemaVersion, AppData.currentSchemaVersion);
  });
  test('a new-scheme release is newer than the installed legacy version', () {
    final assets = [
      {
        'name': 'lm-chat-fork-0.1.1-TC1.apk',
        'browser_download_url': 'https://github.com/creator-mine/lm-chat/releases/download/v0.1.1-TC1/lm-chat-fork-0.1.1-TC1.apk',
        'size': 123,
        'digest': 'sha256:$_hash',
      },
    ];
    final info = UpdateService.parseRelease(
      _release(tag: 'v0.1.1-TC1', assets: assets),
      platform: 'android',
      currentVersion: _current('0.1.1-c3'),
    );

    expect(info, isNotNull);
    expect(info!.version.kind, UpdateKind.technical);
    expect(info.version.area, UpdateArea.colibri);
    expect(info.assetName, 'lm-chat-fork-0.1.1-TC1.apk');
  });

  test('older releases are available when rollback is requested', () {
    final assets = [
      {
        'name': 'lm-chat-fork-c2.apk',
        'browser_download_url': 'https://github.com/creator-mine/lm-chat/releases/download/v0.1.1-c2/lm-chat-fork-c2.apk',
        'size': 123,
        'digest': 'sha256:$_hash',
      },
    ];
    final release = _release(tag: 'v0.1.1-c2', assets: assets);
    expect(
      UpdateService.parseRelease(
        release,
        platform: 'android',
        currentVersion: _current('0.1.1-c3'),
      ),
      isNull,
    );
    expect(
      UpdateService.parseRelease(
        release,
        platform: 'android',
        currentVersion: _current('0.1.1-c3'),
        includeOlder: true,
      )?.version.label,
      '0.1.1-c2',
    );
  });
  test('Android never falls back to the official universal APK', () {
    final assets = [
      {
        'name': 'lm-chat-universal.apk',
        'browser_download_url': 'https://github.com/creator-mine/lm-chat/releases/download/v0.1.1-FC1/lm-chat-universal.apk',
        'size': 123,
        'digest': 'sha256:$_hash',
      },
    ];
    expect(
      () => UpdateService.parseRelease(
        _release(tag: 'v0.1.1-FC1', assets: assets),
        platform: 'android',
        currentVersion: _current('0.1.1-c3'),
      ),
      throwsA(isA<UpdateException>()),
    );
  });
}
