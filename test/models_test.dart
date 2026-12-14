import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:polyvoice_glass/models/translation_models.dart';

void main() {
  group('AppLanguage metadata', () {
    test('supports all four cross-language targets', () {
      expect(
        AppLanguage.values.map((e) => e.code).toList(),
        ['en', 'ur', 'uz', 'ru'],
      );
    });

    test('sets RTL only for Urdu', () {
      expect(AppLanguage.urdu.isRtl, isTrue);
      expect(AppLanguage.urdu.textDirection, TextDirection.rtl);
      expect(AppLanguage.english.textDirection, TextDirection.ltr);
      expect(AppLanguage.uzbek.textDirection, TextDirection.ltr);
      expect(AppLanguage.russian.textDirection, TextDirection.ltr);
    });

    test('formats M2M100 language tokens correctly', () {
      expect(AppLanguage.english.m2mToken, '__en__');
      expect(AppLanguage.urdu.m2mToken, '__ur__');
      expect(AppLanguage.uzbek.m2mToken, '__uz__');
      expect(AppLanguage.russian.m2mToken, '__ru__');
    });
  });

  group('DownloadProgressSnapshot', () {
    test('computes byte fraction safely', () {
      const snap = DownloadProgressSnapshot(
        state: EngineReadinessState.downloading,
        receivedBytes: 50,
        totalBytes: 200,
        currentArtifactName: 'Encoder',
        completedFiles: 1,
        totalFiles: 4,
      );
      expect(snap.fraction, closeTo(0.25, 0.0001));
    });
  });
}
