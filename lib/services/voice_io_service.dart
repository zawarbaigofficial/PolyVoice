import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/translation_models.dart';
import 'm2m100_onnx_service.dart';

/// Coordinates Speech-to-Text, M2M100 ONNX translation, and Text-to-Speech
/// using a strict turn-based state machine (`idle` -> `listening` ->
/// `translating` -> `speaking` -> `idle`) to eliminate audio feedback loops.
class VoiceIoService extends ChangeNotifier {
  VoiceIoService({
    required M2M100OnnxService translationEngine,
  }) : _translationEngine = translationEngine;

  final M2M100OnnxService _translationEngine;
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();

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

  Completer<void>? _ttsCompleter;
  bool _disposed = false;
  bool _isFinalizingSpeech = false;

  ConversationTurnState get turnState => _turnState;
  VoiceInputMode get inputMode => _inputMode;
  bool get faceToFaceMode => _faceToFaceMode;
  bool get autoSpeakReplies => _autoSpeakReplies;
  AppLanguage get sourceLang => _sourceLang;
  AppLanguage get targetLang => _targetLang;
  SpeakerSide get activeSpeakerSide => _activeSpeakerSide;
  bool get sttEngineReady => _sttEngineReady;
  bool get micPermissionDenied => _micPermissionDenied;
  double get soundLevel => _soundLevel;
  String get liveTranscript => _liveTranscript;
  String? get statusNote => _statusNote;
  String? get lastError => _lastError;
  List<ConversationMessage> get messages => List.unmodifiable(_messages);
  Map<AppLanguage, LanguageVoiceSupport> get voiceSupport =>
      Map.unmodifiable(_voiceSupport);

  bool get canUseVoiceForCurrentSource =>
      _sttEngineReady &&
      !_micPermissionDenied &&
      (_voiceSupport[_sourceLang]?.sttAvailable ?? true);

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
        _micPermissionDenied = requested.isDenied || requested.isPermanentlyDenied;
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
    for (final lang in AppLanguage.values) {
      final sttLocale = _matchSttLocale(lang);
      final ttsLocale = await _matchTtsLocale(lang);
      _voiceSupport[lang] = LanguageVoiceSupport(
        language: lang,
        sttAvailable: _sttEngineReady && sttLocale != null,
        ttsAvailable: ttsLocale != null,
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
        'Type your message instead.',
      );
      return;
    }

    if (speakerSide != null && speakerSide != _activeSpeakerSide) {
      swapLanguages();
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
          // Normalize platform dB range (-2..10 or 0..60) cleanly into 0..1.
          _soundLevel = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
          notifyListeners();
        },
      );
    } catch (e) {
      _setError('Could not start voice input. You can type your text below.');
    }
  }

  Future<void> stopListeningAndTranslate() async {
    if (_turnState != ConversationTurnState.listening) return;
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

  Future<void> cancelActiveTurn() async {
    try {
      if (_stt.isListening) {
        await _stt.cancel();
      }
    } catch (_) {}
    await stopSpeaking();
    _liveTranscript = '';
    _soundLevel = 0.0;
    _lastError = null;
    _setTurnState(ConversationTurnState.idle);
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
    _completeTtsWaiter();
    if (_turnState == ConversationTurnState.speaking) {
      _setTurnState(ConversationTurnState.idle);
    }
  }

  void _handleSttResult(SpeechRecognitionResult result) {
    if (_disposed) return;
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
    if (_disposed) return;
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
    if (_disposed) return;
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

      final tgtTtsAvailable = _voiceSupport[tgt]?.ttsAvailable ?? false;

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

    final support = _voiceSupport[language];
    if (support == null || !support.ttsAvailable || support.ttsLocaleId == null) {
      _statusNote =
          'No voice pack installed for ${language.englishName} on this device.';
      _setTurnState(ConversationTurnState.idle);
      return;
    }

    // Strict pause of STT before TTS starts to prevent acoustic feedback loops.
    try {
      if (_stt.isListening) {
        await _stt.stop();
      }
    } catch (_) {}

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

  void _completeTtsWaiter() {
    final completer = _ttsCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _ttsCompleter = null;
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
    unawaited(_stt.cancel());
    unawaited(_tts.stop());
    _completeTtsWaiter();
    super.dispose();
  }
}
