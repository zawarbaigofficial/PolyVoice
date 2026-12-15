import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../models/translation_models.dart';

/// Offline speech-to-text (Whisper base INT8) and text-to-speech (Piper VITS)
/// engine using sherpa-onnx. All four app languages work without internet once
/// the offline voice models are downloaded.
class OfflineVoiceEngine {
  bool _bindingsReady = false;
  sherpa.OfflineRecognizer? _recognizer;
  String? _recognizerLanguageCode;
  sherpa.OfflineTts? _tts;
  AppLanguage? _ttsLanguage;
  bool _uzbekPrepared = false;

  static String _join(String dir, List<String> parts) {
    final sep = Platform.pathSeparator;
    return [dir, ...parts].join(sep);
  }

  static String _ttsDir(String modelDir, AppLanguage language) =>
      _join(modelDir, ['voice', 'tts', language.code]);

  static String _espeakDataDir(String modelDir, AppLanguage language) =>
      _join(_ttsDir(modelDir, language), ['espeak-ng-data']);

  static String _whisperDir(String modelDir) =>
      _join(modelDir, ['voice', 'whisper']);

  static String _ttsModelPath(String modelDir, AppLanguage language) {
    final dir = _ttsDir(modelDir, language);
    switch (language) {
      case AppLanguage.english:
        return _join(dir, ['en_US-amy-low.onnx']);
      case AppLanguage.urdu:
        return _join(dir, ['ur_PK-fasih-medium.onnx']);
      case AppLanguage.russian:
        return _join(dir, ['ru_RU-denis-medium.onnx']);
      case AppLanguage.uzbek:
        return _join(dir, ['uz_UZ-cv30fd02-sherpa.onnx']);
    }
  }

  static bool _ttsFilesReady(String modelDir, AppLanguage language) {
    final dir = _ttsDir(modelDir, language);
    if (language == AppLanguage.uzbek) {
      final raw = File(_join(dir, ['uz_UZ-cv30fd02-medium.onnx']));
      final patched = File(_join(dir, ['uz_UZ-cv30fd02-sherpa.onnx']));
      final config = File(_join(dir, ['uz_UZ-cv30fd02-medium.onnx.json']));
      final dataDir = _espeakDataDir(modelDir, AppLanguage.english);
      return (raw.existsSync() || patched.existsSync()) &&
          config.existsSync() &&
          File(_join(dataDir, ['phontab'])).existsSync();
    }
    final dataDir = _espeakDataDir(modelDir, language);
    return File(_ttsModelPath(modelDir, language)).existsSync() &&
        File(_join(dir, ['tokens.txt'])).existsSync() &&
        File(_join(dataDir, ['phontab'])).existsSync();
  }

  /// Returns true when all offline voice model files exist on disk.
  ///
  /// For Uzbek the converted ONNX and tokens file are created on first use
  /// from the downloaded raw Piper model and its JSON config.
  static bool voiceModelsAvailable(String modelDir) {
    final whisper = _whisperDir(modelDir);
    final whisperOk = File(_join(whisper, ['base-encoder.int8.onnx']))
            .existsSync() &&
        File(_join(whisper, ['base-decoder.int8.onnx'])).existsSync() &&
        File(_join(whisper, ['base-tokens.txt'])).existsSync();
    if (!whisperOk) return false;
    for (final language in AppLanguage.values) {
      if (!_ttsFilesReady(modelDir, language)) return false;
    }
    return true;
  }

  Future<void> ensureBindings() async {
    if (_bindingsReady) return;
    await sherpa.initBindingsAsync();
    _bindingsReady = true;
  }

  Future<String> transcribe({
    required Float32List samples,
    required int sampleRate,
    required AppLanguage language,
    required String modelDir,
  }) async {
    await ensureBindings();
    final recognizer = _getRecognizer(modelDir, language);
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      recognizer.decode(stream);
      return recognizer.getResult(stream).text.trim();
    } finally {
      stream.free();
    }
  }

  sherpa.OfflineRecognizer _getRecognizer(
    String modelDir,
    AppLanguage language,
  ) {
    if (_recognizer != null && _recognizerLanguageCode == language.code) {
      return _recognizer!;
    }
    _freeRecognizer();
    final whisperDir = _whisperDir(modelDir);
    final threads = Platform.numberOfProcessors >= 4 ? 2 : 1;
    final config = sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: _join(whisperDir, ['base-encoder.int8.onnx']),
          decoder: _join(whisperDir, ['base-decoder.int8.onnx']),
          language: language.code,
          task: 'transcribe',
        ),
        tokens: _join(whisperDir, ['base-tokens.txt']),
        modelType: 'whisper',
        debug: false,
        numThreads: threads,
      ),
    );
    final recognizer = sherpa.OfflineRecognizer(config);
    _recognizer = recognizer;
    _recognizerLanguageCode = language.code;
    return recognizer;
  }

  Future<void> synthesizeToWavFile({
    required String text,
    required AppLanguage language,
    required String modelDir,
    required String outputPath,
    double speed = 0.9,
  }) async {
    await ensureBindings();
    final tts = await _getTts(modelDir, language);
    final audio = tts.generate(text: text.trim(), sid: 0, speed: speed);
    if (audio.samples.isEmpty) {
      throw StateError('Offline voice generated no audio.');
    }
    final out = File(outputPath);
    await out.parent.create(recursive: true);
    final ok = sherpa.writeWave(
      filename: outputPath,
      samples: audio.samples,
      sampleRate: audio.sampleRate,
    );
    if (!ok) {
      throw StateError('Could not write offline voice audio file.');
    }
  }

  Future<sherpa.OfflineTts> _getTts(
    String modelDir,
    AppLanguage language,
  ) async {
    if (_tts != null && _ttsLanguage == language) {
      return _tts!;
    }
    if (language == AppLanguage.uzbek && !_uzbekPrepared) {
      await _prepareUzbekModel(modelDir);
      _uzbekPrepared = true;
    }
    _freeTts();
    final dir = _ttsDir(modelDir, language);
    final tokens = language == AppLanguage.uzbek
        ? _join(dir, ['uz_tokens.txt'])
        : _join(dir, ['tokens.txt']);
    final dataDir = language == AppLanguage.uzbek
        ? _espeakDataDir(modelDir, AppLanguage.english)
        : _espeakDataDir(modelDir, language);
    final threads = Platform.numberOfProcessors >= 4 ? 2 : 1;
    final config = sherpa.OfflineTtsConfig(
      model: sherpa.OfflineTtsModelConfig(
        vits: sherpa.OfflineTtsVitsModelConfig(
          model: _ttsModelPath(modelDir, language),
          tokens: tokens,
          dataDir: dataDir,
          lexicon: '',
          noiseScale: 0.667,
          noiseScaleW: 0.8,
          lengthScale: 1.0,
        ),
        numThreads: threads,
        debug: false,
      ),
    );
    final tts = sherpa.OfflineTts(config);
    _tts = tts;
    _ttsLanguage = language;
    return tts;
  }

  /// Raw Piper Uzbek model has no sherpa-onnx metadata. Append the metadata
  /// protobuf fields and generate tokens.txt from the downloaded JSON config.
  Future<void> _prepareUzbekModel(String modelDir) async {
    final dir = _ttsDir(modelDir, AppLanguage.uzbek);
    final rawModel = File(_join(dir, ['uz_UZ-cv30fd02-medium.onnx']));
    final configFile = File(_join(dir, ['uz_UZ-cv30fd02-medium.onnx.json']));
    final patched = File(_join(dir, ['uz_UZ-cv30fd02-sherpa.onnx']));
    final tokens = File(_join(dir, ['uz_tokens.txt']));

    if (!await rawModel.exists() || !await configFile.exists()) {
      throw StateError('Uzbek offline voice model is missing.');
    }
    if (await patched.exists() &&
        await patched.length() > await rawModel.length() &&
        await tokens.exists()) {
      return;
    }

    final decoded = jsonDecode(await configFile.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid Uzbek voice config JSON.');
    }
    final audioCfg = decoded['audio'];
    final sampleRate = audioCfg is Map
        ? (audioCfg['sample_rate'] as num?)?.toInt() ?? 22050
        : 22050;
    final nSpeakers = (decoded['num_speakers'] as num?)?.toInt() ?? 1;

    final phonemeMap = decoded['phoneme_id_map'];
    if (phonemeMap is! Map) {
      throw const FormatException('Uzbek voice config has no phoneme map.');
    }
    final tokenLines = StringBuffer();
    for (final entry in phonemeMap.entries) {
      final symbol = entry.key.toString();
      if (symbol == '\n' || symbol.runes.length > 1) continue;
      final value = entry.value;
      if (value is! List || value.isEmpty) continue;
      final id = (value.first as num).toInt();
      tokenLines.writeln('$symbol $id');
    }
    await tokens.writeAsString(tokenLines.toString(), flush: true);

    final metadata = <String, String>{
      'model_type': 'vits',
      'comment': 'piper',
      'language': 'Uzbek',
      'voice': 'uz',
      'version': '1',
      'has_espeak': '1',
      'has_g2pw': '0',
      'n_speakers': '$nSpeakers',
      'sample_rate': '$sampleRate',
    };
    final metaBytes = BytesBuilder();
    for (final entry in metadata.entries) {
      metaBytes.add(_encodeMetadataEntry(entry.key, entry.value));
    }

    final tmp = File('${patched.path}.tmp');
    if (await tmp.exists()) await tmp.delete();
    final sink = tmp.openWrite();
    await sink.addStream(rawModel.openRead());
    sink.add(metaBytes.takeBytes());
    await sink.flush();
    await sink.close();
    if (await patched.exists()) await patched.delete();
    await tmp.rename(patched.path);
  }

  static List<int> _encodeVarint(int value) {
    final out = <int>[];
    var v = value;
    while (true) {
      final byte = v & 0x7f;
      v >>= 7;
      if (v != 0) {
        out.add(byte | 0x80);
      } else {
        out.add(byte);
        return out;
      }
    }
  }

  static List<int> _encodeLengthDelimited(int fieldNumber, List<int> data) {
    return <int>[
      ..._encodeVarint((fieldNumber << 3) | 2),
      ..._encodeVarint(data.length),
      ...data,
    ];
  }

  static List<int> _encodeStringField(int fieldNumber, String value) {
    return _encodeLengthDelimited(fieldNumber, utf8.encode(value));
  }

  static List<int> _encodeMetadataEntry(String key, String value) {
    // ONNX ModelProto.metadata_props is field 14. Each entry is a
    // StringStringEntryProto with key = field 1 and value = field 2.
    final entry = <int>[
      ..._encodeStringField(1, key),
      ..._encodeStringField(2, value),
    ];
    return _encodeLengthDelimited(14, entry);
  }

  void _freeRecognizer() {
    final recognizer = _recognizer;
    _recognizer = null;
    _recognizerLanguageCode = null;
    if (recognizer != null) {
      try {
        recognizer.free();
      } catch (_) {}
    }
  }

  void _freeTts() {
    final tts = _tts;
    _tts = null;
    _ttsLanguage = null;
    if (tts != null) {
      try {
        tts.free();
      } catch (_) {}
    }
  }

  void dispose() {
    _freeRecognizer();
    _freeTts();
  }
}
