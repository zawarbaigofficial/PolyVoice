import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/translation_models.dart';
import 'services/m2m100_onnx_service.dart';
import 'services/model_download_service.dart';
import 'services/voice_io_service.dart';
import 'ui/conversation_screen.dart';
import 'ui/glass_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PolyVoiceGlassApp());
}

class PolyVoiceGlassApp extends StatefulWidget {
  const PolyVoiceGlassApp({super.key});

  @override
  State<PolyVoiceGlassApp> createState() => _PolyVoiceGlassAppState();
}

class _PolyVoiceGlassAppState extends State<PolyVoiceGlassApp> {
  static const String _prefSourceLang = 'polyvoice_source_lang';
  static const String _prefTargetLang = 'polyvoice_target_lang';

  late final ModelDownloadService _downloadService;
  late final M2M100OnnxService _onnxService;
  late final VoiceIoService _voiceService;

  @override
  void initState() {
    super.initState();
    _downloadService = ModelDownloadService();
    _onnxService = M2M100OnnxService();
    _voiceService = VoiceIoService(translationEngine: _onnxService);
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    final savedSource = AppLanguageX.fromCode(prefs.getString(_prefSourceLang));
    var savedTarget = AppLanguageX.fromCode(
      prefs.getString(_prefTargetLang) ?? AppLanguage.urdu.code,
    );
    if (savedSource == savedTarget) {
      savedTarget = savedSource == AppLanguage.english
          ? AppLanguage.urdu
          : AppLanguage.english;
    }

    _voiceService.setSourceLanguage(savedSource);
    _voiceService.setTargetLanguage(savedTarget);

    await _downloadService.initialize();
    await _voiceService.initialize();

    if (_downloadService.snapshot.state == EngineReadinessState.ready) {
      await _ensureEngineLoaded();
    }
  }

  Future<void> _ensureEngineLoaded() async {
    if (_onnxService.isReady || _onnxService.isLoading) return;
    final paths = await _downloadService.getModelPaths();
    if (!paths.allRequiredFilesExist) return;
    try {
      await _onnxService.initialize(paths);
    } catch (_) {
      // Error details are exposed via onnxService.lastError in SetupSheet.
    }
  }

  Future<void> _saveLanguages(AppLanguage source, AppLanguage target) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSourceLang, source.code);
    await prefs.setString(_prefTargetLang, target.code);
  }

  @override
  void dispose() {
    _voiceService.dispose();
    _onnxService.dispose();
    _downloadService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PolyVoice Glass',
      debugShowCheckedModeBanner: false,
      theme: PolyVoiceTheme.buildTheme(),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('en'),
        Locale('ur'),
        Locale('uz'),
        Locale('ru'),
      ],
      home: ConversationScreen(
        downloadService: _downloadService,
        onnxService: _onnxService,
        voiceService: _voiceService,
        onEnsureEngineLoaded: _ensureEngineLoaded,
        onSaveLanguages: _saveLanguages,
      ),
    );
  }
}
