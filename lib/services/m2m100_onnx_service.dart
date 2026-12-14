import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../models/translation_models.dart';
import 'model_download_service.dart';
import 'sentencepiece_ffi.dart';

class TranslationResult {
  const TranslationResult({
    required this.translatedText,
    required this.inferenceMs,
    required this.generatedTokenCount,
  });

  final String translatedText;
  final int inferenceMs;
  final int generatedTokenCount;
}

/// Manages the quantized INT8 M2M100-418M ONNX encoder/decoder sessions and
/// SentencePiece tokenizer inside a dedicated background Dart [Isolate].
class M2M100OnnxService extends ChangeNotifier {
  Isolate? _workerIsolate;
  ReceivePort? _responsePort;
  SendPort? _workerSendPort;
  StreamSubscription<dynamic>? _responseSub;

  int _nextRequestId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};

  bool _isReady = false;
  bool _isLoading = false;
  int _vocabSize = 0;
  int? _lastInferenceMs;
  int? _lastTokenCount;
  String? _lastError;

  bool get isReady => _isReady;
  bool get isLoading => _isLoading;
  int get vocabSize => _vocabSize;
  int? get lastInferenceMs => _lastInferenceMs;
  int? get lastTokenCount => _lastTokenCount;
  String? get lastError => _lastError;

  Future<void> initialize(ModelPaths paths) async {
    if (_isReady) return;
    if (_isLoading) {
      while (_isLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return;
    }

    if (!paths.allRequiredFilesExist) {
      throw StateError(
        'Model files are missing in ${paths.directory}. Download the offline '
        'language pack first.',
      );
    }

    _isLoading = true;
    _lastError = null;
    notifyListeners();

    try {
      final rootToken = RootIsolateToken.instance;
      if (rootToken == null) {
        throw StateError('RootIsolateToken unavailable on this thread.');
      }

      _responsePort = ReceivePort();
      final readyCompleter = Completer<SendPort>();

      _responseSub = _responsePort!.listen((dynamic message) {
        if (message is SendPort) {
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(message);
          }
          return;
        }
        if (message is Map<String, dynamic>) {
          final id = message['id'] as int?;
          if (id != null && _pendingRequests.containsKey(id)) {
            _pendingRequests.remove(id)!.complete(message);
          }
        }
      });

      _workerIsolate = await Isolate.spawn(
        _onnxWorkerEntryPoint,
        <dynamic>[_responsePort!.sendPort, rootToken],
        debugName: 'polyvoice_m2m100_worker',
      );

      _workerSendPort = await readyCompleter.future.timeout(
        const Duration(seconds: 15),
      );

      final initResp = await _sendCommand(<String, dynamic>{
        'cmd': 'init',
        'encoderPath': paths.encoderPath,
        'decoderPath': paths.decoderPath,
        'sentencePiecePath': paths.sentencePiecePath,
        'vocabJsonPath': paths.vocabJsonPath,
        'threads': _recommendedThreads(),
      }).timeout(const Duration(minutes: 2));

      if (initResp['ok'] != true) {
        throw StateError(
          initResp['error']?.toString() ?? 'Failed to initialize ONNX sessions.',
        );
      }

      _vocabSize = (initResp['vocabSize'] as int?) ?? 128112;
      _isReady = true;
    } catch (e) {
      _lastError = e.toString();
      await disposeEngine();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<TranslationResult> translate({
    required String text,
    required AppLanguage sourceLang,
    required AppLanguage targetLang,
    int maxNewTokens = 128,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TranslationResult(
        translatedText: '',
        inferenceMs: 0,
        generatedTokenCount: 0,
      );
    }

    if (sourceLang == targetLang) {
      return TranslationResult(
        translatedText: trimmed,
        inferenceMs: 0,
        generatedTokenCount: 0,
      );
    }

    if (!_isReady || _workerSendPort == null) {
      throw StateError('Translation engine is not loaded yet.');
    }

    final response = await _sendCommand(<String, dynamic>{
      'cmd': 'translate',
      'text': trimmed,
      'sourceLangCode': sourceLang.code,
      'targetLangCode': targetLang.code,
      'maxNewTokens': maxNewTokens,
    }).timeout(const Duration(seconds: 90));

    if (response['ok'] != true) {
      throw StateError(
        response['error']?.toString() ?? 'Translation inference failed.',
      );
    }

    final translated = response['text']?.toString() ?? '';
    final elapsedMs = (response['elapsedMs'] as int?) ?? 0;
    final tokenCount = (response['tokenCount'] as int?) ?? 0;

    _lastInferenceMs = elapsedMs;
    _lastTokenCount = tokenCount;
    notifyListeners();

    return TranslationResult(
      translatedText: translated,
      inferenceMs: elapsedMs,
      generatedTokenCount: tokenCount,
    );
  }

  Future<Map<String, dynamic>> _sendCommand(Map<String, dynamic> payload) {
    final sendPort = _workerSendPort;
    if (sendPort == null) {
      return Future.error(StateError('Worker isolate is not running.'));
    }
    final id = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[id] = completer;
    sendPort.send(<String, dynamic>{...payload, 'id': id});
    return completer.future;
  }

  int _recommendedThreads() {
    final cores = Platform.numberOfProcessors;
    if (cores >= 8) return 4;
    if (cores >= 4) return 2;
    return 1;
  }

  Future<void> disposeEngine() async {
    _isReady = false;
    if (_workerSendPort != null) {
      try {
        await _sendCommand(<String, dynamic>{'cmd': 'dispose'})
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }

    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Translation engine disposed.'));
      }
    }
    _pendingRequests.clear();

    await _responseSub?.cancel();
    _responseSub = null;
    _responsePort?.close();
    _responsePort = null;
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
    _workerSendPort = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(disposeEngine());
    super.dispose();
  }
}

/// Top-level background Isolate entry point.
Future<void> _onnxWorkerEntryPoint(List<dynamic> args) async {
  final SendPort mainSendPort = args[0] as SendPort;
  final RootIsolateToken rootToken = args[1] as RootIsolateToken;

  // Must be called before using flutter_onnxruntime MethodChannels in an Isolate.
  BackgroundIsolateBinaryMessenger.ensureInitialized(rootToken);

  final ReceivePort workerReceivePort = ReceivePort();
  mainSendPort.send(workerReceivePort.sendPort);

  final ort = OnnxRuntime();
  OrtSession? encoderSession;
  OrtSession? decoderSession;
  SentencePieceFfi? tokenizer;

  await for (final dynamic raw in workerReceivePort) {
    if (raw is! Map<String, dynamic>) continue;
    final int? requestId = raw['id'] as int?;
    final String cmd = raw['cmd']?.toString() ?? '';

    if (cmd == 'init') {
      try {
        final encoderPath = raw['encoderPath'] as String;
        final decoderPath = raw['decoderPath'] as String;
        final spPath = raw['sentencePiecePath'] as String;
        final vocabPath = raw['vocabJsonPath'] as String?;
        final threads = (raw['threads'] as int?) ?? 2;

        tokenizer?.dispose();
        tokenizer = await SentencePieceFfi.load(
          sentencePieceModelPath: spPath,
          vocabJsonPath: vocabPath,
        );

        await encoderSession?.close();
        await decoderSession?.close();

        final sessionOptions = OrtSessionOptions(
          intraOpNumThreads: threads,
          interOpNumThreads: 1,
        );

        encoderSession = await ort.createSession(
          encoderPath,
          options: sessionOptions,
        );
        decoderSession = await ort.createSession(
          decoderPath,
          options: sessionOptions,
        );

        mainSendPort.send(<String, dynamic>{
          'id': requestId,
          'ok': true,
          'vocabSize': tokenizer.vocabSize,
        });
      } catch (e) {
        mainSendPort.send(<String, dynamic>{
          'id': requestId,
          'ok': false,
          'error': e.toString(),
        });
      }
    } else if (cmd == 'translate') {
      try {
        if (encoderSession == null ||
            decoderSession == null ||
            tokenizer == null) {
          throw StateError('ONNX sessions are not initialized.');
        }

        final stopwatch = Stopwatch()..start();
        final text = raw['text'] as String;
        final sourceLang =
            AppLanguageX.fromCode(raw['sourceLangCode'] as String?);
        final targetLang =
            AppLanguageX.fromCode(raw['targetLangCode'] as String?);
        final maxNewTokens = (raw['maxNewTokens'] as int?) ?? 128;

        final result = await _runM2M100Translation(
          encoderSession: encoderSession,
          decoderSession: decoderSession,
          tokenizer: tokenizer,
          sourceText: text,
          sourceLang: sourceLang,
          targetLang: targetLang,
          maxNewTokens: maxNewTokens,
        );
        stopwatch.stop();

        mainSendPort.send(<String, dynamic>{
          'id': requestId,
          'ok': true,
          'text': result.translatedText,
          'tokenCount': result.generatedTokenCount,
          'elapsedMs': stopwatch.elapsedMilliseconds,
        });
      } catch (e) {
        mainSendPort.send(<String, dynamic>{
          'id': requestId,
          'ok': false,
          'error': e.toString(),
        });
      }
    } else if (cmd == 'dispose') {
      await encoderSession?.close();
      await decoderSession?.close();
      encoderSession = null;
      decoderSession = null;
      tokenizer?.dispose();
      tokenizer = null;
      mainSendPort.send(<String, dynamic>{'id': requestId, 'ok': true});
      workerReceivePort.close();
      break;
    }
  }
}

Future<TranslationResult> _runM2M100Translation({
  required OrtSession encoderSession,
  required OrtSession decoderSession,
  required SentencePieceFfi tokenizer,
  required String sourceText,
  required AppLanguage sourceLang,
  required AppLanguage targetLang,
  required int maxNewTokens,
}) async {
  final sourceIds = tokenizer.encodeForM2M100(sourceText, sourceLang);
  final seqLen = sourceIds.length;
  final attentionMask = List<int>.filled(seqLen, 1);

  OrtValue? encInputIdsTensor;
  OrtValue? encAttentionMaskTensor;
  OrtValue? encoderHiddenStates;
  Map<String, OrtValue>? encoderOutputs;

  try {
    encInputIdsTensor = await OrtValue.fromList(
      Int64List.fromList(sourceIds),
      [1, seqLen],
    );
    encAttentionMaskTensor = await OrtValue.fromList(
      Int64List.fromList(attentionMask),
      [1, seqLen],
    );

    final encoderInputs = <String, OrtValue>{};
    for (final name in encoderSession.inputNames) {
      if (name == 'input_ids') {
        encoderInputs[name] = encInputIdsTensor;
      } else if (name == 'attention_mask') {
        encoderInputs[name] = encAttentionMaskTensor;
      }
    }

    encoderOutputs = await encoderSession.run(encoderInputs);
    final hiddenKey = encoderSession.outputNames.contains('last_hidden_state')
        ? 'last_hidden_state'
        : encoderSession.outputNames.first;
    encoderHiddenStates = encoderOutputs[hiddenKey];
    if (encoderHiddenStates == null) {
      throw StateError('Encoder produced no hidden state tensor.');
    }

    // M2M100 starts with decoder_start_token_id = </s> (2), followed by forced
    // target language token `__xx__`.
    final targetLangId = tokenizer.getLanguageTokenId(targetLang);
    final decoderIds = <int>[SentencePieceFfi.eosTokenId, targetLangId];
    final generatedTokens = <int>[];

    int repeatStreak = 0;
    int? previousToken;

    for (int step = 0; step < maxNewTokens; step++) {
      OrtValue? decInputIdsTensor;
      Map<String, OrtValue>? decoderOutputs;

      try {
        decInputIdsTensor = await OrtValue.fromList(
          Int64List.fromList(decoderIds),
          [1, decoderIds.length],
        );

        final decoderInputs = <String, OrtValue>{};
        for (final name in decoderSession.inputNames) {
          if (name == 'input_ids' || name == 'decoder_input_ids') {
            decoderInputs[name] = decInputIdsTensor;
          } else if (name == 'encoder_hidden_states') {
            decoderInputs[name] = encoderHiddenStates;
          } else if (name == 'encoder_attention_mask') {
            decoderInputs[name] = encAttentionMaskTensor;
          }
        }

        decoderOutputs = await decoderSession.run(decoderInputs);
        final logitsKey = decoderSession.outputNames.contains('logits')
            ? 'logits'
            : decoderSession.outputNames.first;
        final logitsTensor = decoderOutputs[logitsKey];
        if (logitsTensor == null) {
          throw StateError('Decoder returned no logits tensor.');
        }

        final rawLogits = await logitsTensor.asList();
        final nextToken = _argmaxLastStep(
          rawLogits,
          seqLen: decoderIds.length,
          vocabSize: tokenizer.vocabSize,
        );

        if (nextToken == SentencePieceFfi.eosTokenId) {
          break;
        }

        if (nextToken == previousToken) {
          repeatStreak++;
          if (repeatStreak >= 6) {
            break;
          }
        } else {
          repeatStreak = 0;
          previousToken = nextToken;
        }

        decoderIds.add(nextToken);
        generatedTokens.add(nextToken);
      } finally {
        decInputIdsTensor?.dispose();
        if (decoderOutputs != null) {
          for (final value in decoderOutputs.values) {
            value.dispose();
          }
        }
      }
    }

    final translated = tokenizer.decodeFromM2M100(generatedTokens);
    return TranslationResult(
      translatedText: translated,
      inferenceMs: 0,
      generatedTokenCount: generatedTokens.length,
    );
  } finally {
    encInputIdsTensor?.dispose();
    encAttentionMaskTensor?.dispose();
    if (encoderOutputs != null) {
      for (final value in encoderOutputs.values) {
        value.dispose();
      }
    }
  }
}

/// Extracts the argmax token index from the final decoder timestep logits,
/// supporting both nested `[1][seqLen][vocabSize]` and flat `[1 * seqLen * vocabSize]`
/// shapes returned across platform channels.
int _argmaxLastStep(
  List<dynamic> rawLogits, {
  required int seqLen,
  required int vocabSize,
}) {
  if (rawLogits.isEmpty) {
    return SentencePieceFfi.eosTokenId;
  }

  List<dynamic> lastStepLogits;
  final first = rawLogits.first;
  if (first is List) {
    // Nested [batch][seqLen][vocabSize] or [seqLen][vocabSize]
    if (first.isNotEmpty && first.first is List) {
      final seqList = first;
      lastStepLogits = seqList.last as List<dynamic>;
    } else {
      lastStepLogits = rawLogits.last as List<dynamic>;
    }
  } else {
    // Flattened tensor: take the final [vocabSize] slice.
    final effectiveVocab =
        vocabSize > 0 ? vocabSize : (rawLogits.length ~/ seqLen);
    final start = (rawLogits.length - effectiveVocab).clamp(0, rawLogits.length);
    lastStepLogits = rawLogits.sublist(start);
  }

  int bestIdx = SentencePieceFfi.eosTokenId;
  double bestVal = double.negativeInfinity;

  for (int i = 0; i < lastStepLogits.length; i++) {
    // Suppress <pad> (1) and <s> (0) during greedy decoding.
    if (i == SentencePieceFfi.padTokenId || i == SentencePieceFfi.bosTokenId) {
      continue;
    }
    final v = (lastStepLogits[i] as num).toDouble();
    if (v > bestVal) {
      bestVal = v;
      bestIdx = i;
    }
  }
  return bestIdx;
}
