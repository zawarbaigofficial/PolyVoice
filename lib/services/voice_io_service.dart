import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/translation_models.dart';
import 'm2m100_onnx_service.dart';
import 'model_download_service.dart';
import 'offline_voice_engine.dart';

/// Coordinates offline Speech-to-Text (Whisper), M2M100 ONNX translation, and
/// offline Text-to-Speech (Piper) using a strict turn-based state machine
/// (`idle` -> `listening` -> `translating` -> `speaking` -> `idle`).
///
/// If the offline voice models are not downloaded yet, it falls back to the
/// device speech recognizer and system TTS where available.
class VoiceIoService extends ChangeNotifier {
  VoiceIoService({
    required M2M100OnnxService translationEngine,
    required ModelDownloadService downloadService,
  })  : _translationEngine = translationEngine,
        _downloadService = downloadService;

  final M2M100OnnxService _translationEngine;
  final ModelDownloadService _downloadService;
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  final OfflineVoiceEngine _offlineVoice = OfflineVoiceEngine();

  ConversationTurnState _turnState = ConversationTurnState.idle;
  VoiceInputMode _inputMode = VoiceInputMode.pushToTalk;
  bool _faceToFaceMode = false;
  bool _autoSpeakReplies = true;

  AppLanguage _sourceLang = AppLanguage.english;
  AppLanguage _targetLang = AppLanguage.urdu;
  SpeakerSide _activeSpeakerSide = SpeakerSide.primary;

  bool _sttEngineReady = false;
  bool _micPermissionDenied = false;
  double _soundLevel = 0.0;
  String _liveTranscript = '';
  String? _statusNote;
  String? _lastError;

  final List<ConversationMessage> _messages = [];
  final Map<AppLanguage, LanguageVoiceSupport> _voiceSupport = {};
  List<LocaleName> _sttLocales = const [];

  bool _offlineVoiceReady = false;
  String _modelDir = '';

  StreamSubscription<Uint8List>? _recordSub;
  final BytesBuilder _pcmBytes = BytesBuilder();
  bool _isRecording = false;
  bool _hasSpeech = false;
  int _silenceMs = 0;
  int _totalRecordMs = 0;
  bool _isFinalizingStop = false;

  Completer<void>? _ttsCompleter;
  Completer<void>? _playbackCompleter;
  bool _disposed = false;
  bool _isFinalizingSpeech = false;

  ConversationTurnState get turnState => _turnState;
  VoiceInputMode get inputMode => _inputMode;
  bool get faceToFaceMode => _faceToFaceMode;
  bool get autoSpeakReplies => _autoSpeakReplies;
  AppLanguage get sourceLang => _sourceLang;
  AppLanguage get targetLang => _targetLang;
  SpeakerSide get activeSpeakerSide => _activeSpeakerSide;
  bool get sttEngineReady => _offlineVoiceReady || _sttEngineReady;
  bool get offlineVoiceReady => _offlineVoiceReady;
  bool get micPermissionDenied => _micPermissionDenied;
  double get soundLevel => _soundLevel;
  String get liveTranscript => _liveTranscript;
  String? get statusNote => _statusNote;
  String? get lastError => _lastError;
  List<ConversationMessage> get messages => List.unmodifiable(_messages);
  Map<AppLanguage, LanguageVoiceSupport> get voiceSupport =>
      Map.unmodifiable(_voiceSupport);

  bool get canUseVoiceForCurrentSource {
    if (_micPermissionDenied) return false;
    final support = _voiceSupport[_sourceLang];
    if (support == null) return _offlineVoiceReady;
    return support.sttAvailable && (_offlineVoiceReady || _sttEngineReady);
  }

  Future<void> initialize() async {
    await _configureTts();
    await _initSpeechRecognizer();
    await refreshVoiceSupport();
  }

  Future<void> _configureTts() async {
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setSpeechRate(0.48);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);

      _tts.setCompletionHandler(() {
        _completeTtsWaiter();
      });
      _tts.setCancelHandler(() {
        _completeTtsWaiter();
      });
      _tts.setErrorHandler((dynamic msg) {
        _completeTtsWaiter();
      });
    } catch (_) {
      // TTS initialization errors are surfaced per-language via voiceSupport.
    }
  }

  Future<void> _initSpeechRecognizer() async {
    try {
      final micStatus = await Permission.microphone.status;
      if (micStatus.isDenied) {
        final requested = await Permission.microphone.request();
        _micPermissionDenied =
            requested.isDenied || requested.isPermanentlyDenied;
      } else {
        _micPermissionDenied = micStatus.isPermanentlyDenied;
      }
    } catch (_) {
      // Desktop platforms where permission_handler is a no-op still proceed.
    }

    try {
      _sttEngineReady = await _stt.initialize(
        onStatus: _handleSttStatus,
        onError: _handleSttError,
        finalTimeout: const Duration(seconds: 2),
      );
      if (_sttEngineReady) {
        _sttLocales = await _stt.locales();
      }
    } catch (_) {
      _sttEngineReady = false;
      _sttLocales = const [];
    }
    notifyListeners();
  }

  Future<void> refreshVoiceSupport() async {
    try {
      final paths = await _downloadService.getModelPaths();
      _modelDir = paths.directory;
      _offlineVoiceReady =
          OfflineVoiceEngine.voiceModelsAvailable(paths.directory);
    } catch (_) {
      _offlineVoiceReady = false;
    }

    for (final lang in AppLanguage.values) {
      final sttLocale = _offlineVoiceReady ? 'offline-whisper' : _matchSttLocale(lang);
      final ttsLocale =
          _offlineVoiceReady ? 'offline-piper' : await _matchTtsLocale(lang);
      _voiceSupport[lang] = LanguageVoiceSupport(
        language: lang,
        sttAvailable:
            _offlineVoiceReady || (_sttEngineReady && sttLocale != null),
        ttsAvailable: _offlineVoiceReady || ttsLocale != null,
        sttLocaleId: sttLocale,
        ttsLocaleId: ttsLocale,
      );
    }
    notifyListeners();
  }

  String? _matchSttLocale(AppLanguage lang) {
    if (!_sttEngineReady || _sttLocales.isEmpty) return null;
    final availableLower = <String, String>{
      for (final l in _sttLocales)
        l.localeId.toLowerCase().replaceAll('_', '-'): l.localeId,
    };

    for (final candidate in lang.sttLocaleCandidates) {
      final norm = candidate.toLowerCase().replaceAll('_', '-');
      if (availableLower.containsKey(norm)) {
        return availableLower[norm];
      }
    }

    // Prefix fallback (e.g., `ur` matches `ur-PK`).
    for (final entry in availableLower.entries) {
      if (entry.key.startsWith('${lang.code}-') || entry.key == lang.code) {
        return entry.value;
      }
    }
    return null;
  }

  Future<String?> _matchTtsLocale(AppLanguage lang) async {
    for (final candidate in lang.ttsLocaleCandidates) {
      try {
        final dynamic available = await _tts.isLanguageAvailable(candidate);
        if (available == true || available == 1) {
          return candidate;
        }
      } catch (_) {
        // Continue trying remaining candidates.
      }
    }
    return null;
  }

  void setSourceLanguage(AppLanguage lang) {
    if (_sourceLang == lang) return;
    if (lang == _targetLang) {
      _targetLang = _sourceLang;
    }
    _sourceLang = lang;
    _lastError = null;
    notifyListeners();
  }

  void setTargetLanguage(AppLanguage lang) {
    if (_targetLang == lang) return;
    if (lang == _sourceLang) {
      _sourceLang = _targetLang;
    }
    _targetLang = lang;
    _lastError = null;
    notifyListeners();
  }

  void swapLanguages() {
    final prevSource = _sourceLang;
    _sourceLang = _targetLang;
    _targetLang = prevSource;
    _activeSpeakerSide = _activeSpeakerSide == SpeakerSide.primary
        ? SpeakerSide.partner
        : SpeakerSide.primary;
    _lastError = null;
    notifyListeners();
  }

  void setInputMode(VoiceInputMode mode) {
    _inputMode = mode;
    notifyListeners();
  }

  void setFaceToFaceMode(bool enabled) {
    _faceToFaceMode = enabled;
    notifyListeners();
  }

  void setAutoSpeakReplies(bool enabled) {
    _autoSpeakReplies = enabled;
    notifyListeners();
  }

  void clearConversation() {
    _messages.clear();
    _lastError = null;
    _statusNote = null;
    notifyListeners();
  }

  Future<void> openMicSettings() async {
    await openAppSettings();
    await _initSpeechRecognizer();
    await refreshVoiceSupport();
  }

  Future<bool> _ensureMicPermission() async {
    try {
      final granted = await _recorder.hasPermission();
      if (granted) {
        _micPermissionDenied = false;
        return true;
      }
    } catch (_) {
      // Fall through to permission_handler below.
    }
    try {
      final status = await Permission.microphone.request();
      if (status.isGranted) {
        _micPermissionDenied = false;
        return true;
      }
      _micPermissionDenied = status.isDenied || status.isPermanentlyDenied;
    } catch (_) {
      // Desktop platforms where permission_handler is a no-op.
    }
    return false;
  }

  /// Starts listening for voice input from [speakerSide].
  /// Strictly refuses to listen while TTS is speaking to prevent feedback loops.
  Future<void> startListening({
    SpeakerSide? speakerSide,
  }) async {
    if (_turnState == ConversationTurnState.translating) return;

    // Ensure TTS playback is completely stopped before opening the microphone.
    if (_turnState == ConversationTurnState.speaking) {
      await stopSpeaking();
    }

    if (!_translationEngine.isReady) {
      _setError('Download the offline language pack first to translate.');
      return;
    }

    if (speakerSide != null && speakerSide != _activeSpeakerSide) {
      swapLanguages();
    }

    if (_offlineVoiceReady) {
      final micOk = await _ensureMicPermission();
      if (!micOk) {
        _setError(
          'Microphone permission is off. Use the keyboard below or allow mic access.',
        );
        return;
      }
      await _startOfflineRecording();
      return;
    }

    if (!_sttEngineReady) {
      await _initSpeechRecognizer();
      await refreshVoiceSupport();
    }

    if (_micPermissionDenied) {
      _setError(
        'Microphone permission is off. Use the keyboard below or allow mic access.',
      );
      return;
    }

    final support = _voiceSupport[_sourceLang];
    if (!_sttEngineReady || support == null || !support.sttAvailable) {
      _setError(
        'Voice input for ${_sourceLang.englishName} is unavailable on this device. '
        'Download the offline voice pack in Setup, or type your message instead.',
      );
      return;
    }

    _lastError = null;
    _statusNote = null;
    _liveTranscript = '';
    _soundLevel = 0.0;
    _isFinalizingSpeech = false;
    _setTurnState(ConversationTurnState.listening);

    try {
      await _stt.listen(
        listenOptions: SpeechListenOptions(
          localeId: support.sttLocaleId,
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: true,
          pauseFor: const Duration(seconds: 2),
          listenFor: const Duration(seconds: 45),
        ),
        onResult: _handleSttResult,
        onSoundLevelChange: (level) {
          _soundLevel = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
          notifyListeners();
        },
      );
    } catch (e) {
      _setError('Could not start voice input. You can type your text below.');
    }
  }

  Future<void> _startOfflineRecording() async {
    _lastError = null;
    _statusNote = null;
    _liveTranscript = '';
    _soundLevel = 0.0;
    _pcmBytes.clear();
    _hasSpeech = false;
    _silenceMs = 0;
    _totalRecordMs = 0;
    _isFinalizingSpeech = false;
    _isFinalizingStop = false;
    _setTurnState(ConversationTurnState.listening);

    try {
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      _isRecording = true;
      _recordSub = stream.listen(
        _handleRecordedChunk,
        onError: (Object error) {
          if (_turnState == ConversationTurnState.listening) {
            _setError('Microphone stream error: $error');
          }
        },
      );
    } catch (e) {
      _isRecording = false;
      _setTurnState(ConversationTurnState.idle);
      _setError('Could not start voice input. You can type your text below.');
    }
  }

  void _handleRecordedChunk(Uint8List chunk) {
    if (_disposed || !_isRecording || _isFinalizingStop) return;
    if (_turnState != ConversationTurnState.listening) return;

    _pcmBytes.add(chunk);
    final sampleCount = chunk.lengthInBytes ~/ 2;
    if (sampleCount > 0) {
      final data = ByteData.sublistView(chunk);
      double sumSq = 0;
      for (int i = 0; i < sampleCount; i++) {
        final s = data.getInt16(i * 2, Endian.little) / 32768.0;
        sumSq += s * s;
      }
      final rms = math.sqrt(sumSq / sampleCount);
      _soundLevel = (rms * 8.0).clamp(0.0, 1.0);
      final chunkMs = sampleCount ~/ 16; // 16 samples per ms at 16 kHz
      _totalRecordMs += chunkMs;
      if (rms > 0.012) {
        _hasSpeech = true;
        _silenceMs = 0;
      } else if (_hasSpeech) {
        _silenceMs += chunkMs;
      }
      notifyListeners();

      if (!_isFinalizingStop &&
          _hasSpeech &&
          _silenceMs >= 1600 &&
          _turnState == ConversationTurnState.listening) {
        unawaited(stopListeningAndTranslate());
      } else if (!_isFinalizingStop &&
          !_hasSpeech &&
          _totalRecordMs >= 15000) {
        unawaited(stopListeningAndTranslate());
      } else if (!_isFinalizingStop &&
          _totalRecordMs >= 45000 &&
          _turnState == ConversationTurnState.listening) {
        unawaited(stopListeningAndTranslate());
      }
    }
  }

  Future<void> stopListeningAndTranslate() async {
    if (_turnState != ConversationTurnState.listening) return;

    if (_offlineVoiceReady && _isRecording) {
      if (_isFinalizingStop) return;
      _isFinalizingStop = true;
      try {
        await _recordSub?.cancel();
        _recordSub = null;
        try {
          await _recorder.stop();
        } catch (_) {}
        _isRecording = false;

        final bytes = _pcmBytes.takeBytes();
        _pcmBytes.clear();
        _soundLevel = 0.0;
        notifyListeners();

        if (bytes.lengthInBytes < 3200) {
          _statusNote = 'Didn\'t catch anything — tap the mic to try again.';
          _setTurnState(ConversationTurnState.idle);
          return;
        }

        final samples = _pcm16ToFloat32(bytes);
        _setTurnState(ConversationTurnState.translating);
        try {
          final text = await _offlineVoice.transcribe(
            samples: samples,
            sampleRate: 16000,
            language: _sourceLang,
            modelDir: _modelDir,
          );
          if (_disposed) return;
          final trimmed = text.trim();
          if (trimmed.isEmpty) {
            _statusNote = 'Didn\'t catch anything — tap the mic to try again.';
            _setTurnState(ConversationTurnState.idle);
            return;
          }
          _liveTranscript = trimmed;
          notifyListeners();
          await _processIncomingText(
            text: trimmed,
            isVoiceOrigin: true,
          );
        } catch (e) {
          _setError('Offline voice recognition failed: $e');
        }
      } finally {
        _isFinalizingStop = false;
        _isFinalizingSpeech = false;
      }
      return;
    }

    // System speech-recognizer fallback.
    try {
      await _stt.stop();
    } catch (_) {}

    final pendingText = _liveTranscript.trim();
    if (pendingText.isNotEmpty && !_isFinalizingSpeech) {
      _isFinalizingSpeech = true;
      await _processIncomingText(
        text: pendingText,
        isVoiceOrigin: true,
      );
    } else if (pendingText.isEmpty) {
      _soundLevel = 0.0;
      _setTurnState(ConversationTurnState.idle);
    }
  }

  Float32List _pcm16ToFloat32(Uint8List bytes) {
    final count = bytes.lengthInBytes ~/ 2;
    final data = ByteData.sublistView(bytes);
    final out = Float32List(count);
    for (int i = 0; i < count; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  Future<void> cancelActiveTurn() async {
    await _stopOfflineRecorder();
    try {
      if (_stt.isListening) {
        await _stt.cancel();
      }
    } catch (_) {}
    await stopSpeaking();
    _liveTranscript = '';
    _soundLevel = 0.0;
    _lastError = null;
    _isFinalizingSpeech = false;
    _isFinalizingStop = false;
    _setTurnState(ConversationTurnState.idle);
  }

  Future<void> _stopOfflineRecorder() async {
    await _recordSub?.cancel();
    _recordSub = null;
    if (_isRecording) {
      try {
        await _recorder.stop();
      } catch (_) {}
    }
    _isRecording = false;
    _pcmBytes.clear();
  }

  Future<void> submitTypedText(
    String text, {
    SpeakerSide? speakerSide,
  }) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;

    if (speakerSide != null && speakerSide != _activeSpeakerSide) {
      swapLanguages();
    }

    if (_turnState == ConversationTurnState.listening) {
      await _stopOfflineRecorder();
      try {
        await _stt.cancel();
      } catch (_) {}
    } else if (_turnState == ConversationTurnState.speaking) {
      await stopSpeaking();
    }

    await _processIncomingText(
      text: cleaned,
      isVoiceOrigin: false,
    );
  }

  Future<void> replayMessageAudio(ConversationMessage message) async {
    if (_turnState == ConversationTurnState.listening) {
      await _stopOfflineRecorder();
      try {
        await _stt.stop();
      } catch (_) {}
    }
    await _speakSafely(message.translatedText, message.targetLang);
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}
    _completePlaybackWaiter();
    _completeTtsWaiter();
    if (_turnState == ConversationTurnState.speaking) {
      _setTurnState(ConversationTurnState.idle);
    }
  }

  void _handleSttResult(SpeechRecognitionResult result) {
    if (_disposed || _offlineVoiceReady) return;
    _liveTranscript = result.recognizedWords;
    notifyListeners();

    if (result.finalResult && !_isFinalizingSpeech) {
      final finalText = result.recognizedWords.trim();
      _isFinalizingSpeech = true;
      if (finalText.isEmpty) {
        _soundLevel = 0.0;
        _setTurnState(ConversationTurnState.idle);
        return;
      }
      unawaited(
        _processIncomingText(
          text: finalText,
          isVoiceOrigin: true,
        ),
      );
    }
  }

  void _handleSttStatus(String status) {
    if (_disposed || _offlineVoiceReady) return;
    if ((status == 'done' || status == 'notListening') &&
        _turnState == ConversationTurnState.listening &&
        !_isFinalizingSpeech) {
      final text = _liveTranscript.trim();
      if (text.isNotEmpty) {
        _isFinalizingSpeech = true;
        unawaited(
          _processIncomingText(
            text: text,
            isVoiceOrigin: true,
          ),
        );
      } else {
        _soundLevel = 0.0;
        _setTurnState(ConversationTurnState.idle);
      }
    }
  }

  void _handleSttError(SpeechRecognitionError error) {
    if (_disposed || _offlineVoiceReady) return;
    if (_turnState != ConversationTurnState.listening) return;

    _soundLevel = 0.0;
    if (error.errorMsg == 'error_speech_timeout' ||
        error.errorMsg == 'error_no_match') {
      _statusNote = 'Didn\'t catch anything — tap the mic to try again.';
      _setTurnState(ConversationTurnState.idle);
    } else if (error.errorMsg == 'error_permission') {
      _micPermissionDenied = true;
      _setError('Microphone permission denied. Type your text below instead.');
    } else {
      _setError('Voice recognition unavailable (${error.errorMsg}). Try typing.');
    }
  }

  Future<void> _processIncomingText({
    required String text,
    required bool isVoiceOrigin,
  }) async {
    if (!_translationEngine.isReady) {
      _setError('Translation engine is not ready yet.');
      return;
    }

    // Hard guard: make sure mic is off before translating/speaking.
    await _stopOfflineRecorder();
    try {
      if (_stt.isListening) {
        await _stt.stop();
      }
    } catch (_) {}

    _soundLevel = 0.0;
    _liveTranscript = '';
    _lastError = null;
    _setTurnState(ConversationTurnState.translating);

    final src = _sourceLang;
    final tgt = _targetLang;
    final speaker = _activeSpeakerSide;

    try {
      final translation = await _translationEngine.translate(
        text: text,
        sourceLang: src,
        targetLang: tgt,
      );

      final tgtTtsAvailable = _offlineVoiceReady ||
          (_voiceSupport[tgt]?.ttsAvailable ?? false);

      final message = ConversationMessage(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        sourceLang: src,
        targetLang: tgt,
        sourceText: text,
        translatedText: translation.translatedText.isEmpty
            ? text
            : translation.translatedText,
        timestamp: DateTime.now(),
        speakerSide: speaker,
        isVoiceOrigin: isVoiceOrigin,
        inferenceMs: translation.inferenceMs,
        ttsAvailable: tgtTtsAvailable,
      );

      _messages.add(message);
      notifyListeners();

      if (_autoSpeakReplies && tgtTtsAvailable) {
        await _speakSafely(message.translatedText, tgt);
      } else {
        if (_autoSpeakReplies && !tgtTtsAvailable) {
          _statusNote =
              'Spoken voice for ${tgt.englishName} is not installed on this device; text is shown above.';
        }
        _setTurnState(ConversationTurnState.idle);
      }

      // In Auto-Turn mode after voice input, smoothly hand the turn to the
      // other speaker once TTS playback has completely stopped.
      if (!_disposed &&
          isVoiceOrigin &&
          _inputMode == VoiceInputMode.autoTurn &&
          _turnState == ConversationTurnState.idle) {
        if (_faceToFaceMode) {
          swapLanguages();
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!_disposed &&
            _turnState == ConversationTurnState.idle &&
            canUseVoiceForCurrentSource) {
          unawaited(startListening());
        }
      }
    } catch (e) {
      _setError('Could not translate that phrase: $e');
    } finally {
      _isFinalizingSpeech = false;
    }
  }

  Future<void> _speakSafely(String text, AppLanguage language) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) {
      _setTurnState(ConversationTurnState.idle);
      return;
    }

    // Strict pause of STT before TTS starts to prevent acoustic feedback loops.
    await _stopOfflineRecorder();
    try {
      if (_stt.isListening) {
        await _stt.stop();
      }
    } catch (_) {}

    if (_offlineVoiceReady) {
      await _speakOffline(cleaned, language);
      return;
    }

    final support = _voiceSupport[language];
    if (support == null || !support.ttsAvailable || support.ttsLocaleId == null) {
      _statusNote =
          'No voice pack installed for ${language.englishName} on this device.';
      _setTurnState(ConversationTurnState.idle);
      return;
    }

    _setTurnState(ConversationTurnState.speaking);
    _ttsCompleter = Completer<void>();

    try {
      await _tts.setLanguage(support.ttsLocaleId!);
      await _tts.speak(cleaned);
      await _ttsCompleter?.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () {},
      );
    } catch (_) {
      // Translated text remains visible even if TTS fails on the device.
      _statusNote = 'Audio playback unavailable; text translation shown.';
    } finally {
      _completeTtsWaiter();
      if (!_disposed && _turnState == ConversationTurnState.speaking) {
        _setTurnState(ConversationTurnState.idle);
      }
    }
  }

  Future<void> _speakOffline(String text, AppLanguage language) async {
    _setTurnState(ConversationTurnState.speaking);
    final completer = Completer<void>();
    _playbackCompleter = completer;
    StreamSubscription<void>? completeSub;
    String? wavPath;
    try {
      final tempDir = await getTemporaryDirectory();
      wavPath =
          '${tempDir.path}${Platform.pathSeparator}polyvoice_tts_${DateTime.now().microsecondsSinceEpoch}.wav';
      await _offlineVoice.synthesizeToWavFile(
        text: text,
        language: language,
        modelDir: _modelDir,
        outputPath: wavPath,
      );
      if (_disposed) return;
      await _player.stop();
      completeSub = _player.onPlayerComplete.listen((_) {
        _completePlaybackWaiter();
      });
      await _player.play(DeviceFileSource(wavPath));
      await completer.future.timeout(
        const Duration(seconds: 40),
        onTimeout: () {},
      );
    } catch (_) {
      _statusNote = 'Offline audio playback unavailable; text translation shown.';
    } finally {
      await completeSub?.cancel();
      _completePlaybackWaiter();
      if (wavPath != null) {
        try {
          final file = File(wavPath);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (!_disposed && _turnState == ConversationTurnState.speaking) {
        _setTurnState(ConversationTurnState.idle);
      }
    }
  }

  void _completeTtsWaiter() {
    final completer = _ttsCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _ttsCompleter = null;
  }

  void _completePlaybackWaiter() {
    final completer = _playbackCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _playbackCompleter = null;
  }

  void _setTurnState(ConversationTurnState next) {
    if (_turnState == next) return;
    _turnState = next;
    notifyListeners();
  }

  void _setError(String message) {
    _lastError = message;
    _turnState = ConversationTurnState.error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_recordSub?.cancel());
    unawaited(_recorder.dispose());
    unawaited(_player.dispose());
    unawaited(_stt.cancel());
    unawaited(_tts.stop());
    _offlineVoice.dispose();
    _completePlaybackWaiter();
    _completeTtsWaiter();
    super.dispose();
  }
}
