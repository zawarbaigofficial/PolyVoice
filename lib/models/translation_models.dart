import 'dart:ui';

enum AppLanguage {
  english,
  urdu,
  uzbek,
  russian,
}

extension AppLanguageX on AppLanguage {
  String get code {
    switch (this) {
      case AppLanguage.english:
        return 'en';
      case AppLanguage.urdu:
        return 'ur';
      case AppLanguage.uzbek:
        return 'uz';
      case AppLanguage.russian:
        return 'ru';
    }
  }

  String get shortTag => code.toUpperCase();

  String get englishName {
    switch (this) {
      case AppLanguage.english:
        return 'English';
      case AppLanguage.urdu:
        return 'Urdu';
      case AppLanguage.uzbek:
        return 'Uzbek';
      case AppLanguage.russian:
        return 'Russian';
    }
  }

  String get nativeName {
    switch (this) {
      case AppLanguage.english:
        return 'English';
      case AppLanguage.urdu:
        return 'اردو';
      case AppLanguage.uzbek:
        return 'Oʻzbekcha';
      case AppLanguage.russian:
        return 'Русский';
    }
  }

  bool get isRtl => this == AppLanguage.urdu;

  TextDirection get textDirection =>
      isRtl ? TextDirection.rtl : TextDirection.ltr;

  String get m2mToken => '__${code}__';

  /// Standard Fairseq M2M100 language token IDs used as fallback when
  /// vocab.json is not explicitly loaded.
  int get defaultFairseqLangId {
    switch (this) {
      case AppLanguage.english:
        return 128022;
      case AppLanguage.russian:
        return 128079;
      case AppLanguage.urdu:
        return 128094;
      case AppLanguage.uzbek:
        return 128095;
    }
  }

  List<String> get sttLocaleCandidates {
    switch (this) {
      case AppLanguage.english:
        return const ['en-US', 'en_US', 'en-GB', 'en_GB', 'en'];
      case AppLanguage.urdu:
        return const ['ur-PK', 'ur_PK', 'ur-IN', 'ur_IN', 'ur'];
      case AppLanguage.uzbek:
        return const ['uz-UZ', 'uz_UZ', 'uz'];
      case AppLanguage.russian:
        return const ['ru-RU', 'ru_RU', 'ru'];
    }
  }

  List<String> get ttsLocaleCandidates {
    switch (this) {
      case AppLanguage.english:
        return const ['en-US', 'en-GB', 'en_US', 'en'];
      case AppLanguage.urdu:
        return const ['ur-PK', 'ur-IN', 'ur_PK', 'ur'];
      case AppLanguage.uzbek:
        return const ['uz-UZ', 'uz_UZ', 'uz'];
      case AppLanguage.russian:
        return const ['ru-RU', 'ru_RU', 'ru'];
    }
  }

  List<String> get samplePhrases {
    switch (this) {
      case AppLanguage.english:
        return const [
          'Hello, how can I help you today?',
          'Where is the nearest train station?',
          'Thank you very much for your kindness.',
        ];
      case AppLanguage.urdu:
        return const [
          'السلام علیکم، آپ کیسے ہیں؟',
          'قریب ترین ریلوے اسٹیشن کہاں ہے؟',
          'آپ کی مدد کا بہت شکریہ۔',
        ];
      case AppLanguage.uzbek:
        return const [
          'Assalomu alaykum, ahvolingiz yaxshimi?',
          'Eng yaqin vokzal qayerda joylashgan?',
          'Yordamingiz uchun katta rahmat.',
        ];
      case AppLanguage.russian:
        return const [
          'Здравствуйте, как ваши дела?',
          'Где находится ближайший вокзал?',
          'Большое спасибо за вашу помощь.',
        ];
    }
  }

  static AppLanguage fromCode(String? code) {
    return AppLanguage.values.firstWhere(
      (lang) => lang.code == code,
      orElse: () => AppLanguage.english,
    );
  }
}

enum ConversationTurnState {
  idle,
  listening,
  translating,
  speaking,
  error,
}

enum VoiceInputMode {
  pushToTalk,
  autoTurn,
}

enum SpeakerSide {
  primary,
  partner,
}

enum EngineReadinessState {
  notDownloaded,
  downloading,
  verifying,
  loading,
  ready,
  paused,
  error,
}

class ConversationMessage {
  const ConversationMessage({
    required this.id,
    required this.sourceLang,
    required this.targetLang,
    required this.sourceText,
    required this.translatedText,
    required this.timestamp,
    required this.speakerSide,
    required this.isVoiceOrigin,
    this.inferenceMs,
    this.ttsAvailable = true,
  });

  final String id;
  final AppLanguage sourceLang;
  final AppLanguage targetLang;
  final String sourceText;
  final String translatedText;
  final DateTime timestamp;
  final SpeakerSide speakerSide;
  final bool isVoiceOrigin;
  final int? inferenceMs;
  final bool ttsAvailable;
}

class LanguageVoiceSupport {
  const LanguageVoiceSupport({
    required this.language,
    required this.sttAvailable,
    required this.ttsAvailable,
    this.sttLocaleId,
    this.ttsLocaleId,
  });

  final AppLanguage language;
  final bool sttAvailable;
  final bool ttsAvailable;
  final String? sttLocaleId;
  final String? ttsLocaleId;
}

class ModelArtifactSpec {
  const ModelArtifactSpec({
    required this.id,
    required this.displayName,
    required this.fileName,
    required this.relativeUrlPath,
    required this.minExpectedBytes,
    this.expectedSha256 = '',
    this.requiredForInference = true,
    this.absoluteUrl = '',
    this.relativeDir = '',
    this.isArchive = false,
  });

  final String id;
  final String displayName;
  final String fileName;
  final String relativeUrlPath;
  final int minExpectedBytes;

  /// Optional pinned 64-character lowercase SHA-256 hex digest.
  /// When empty, the downloader checks a remote `checksums.json` manifest
  /// or Hugging Face `x-linked-etag` SHA-256 header if provided.
  final String expectedSha256;
  final bool requiredForInference;

  /// Optional full download URL. When empty, the URL is built from the
  /// configured model base URL plus [relativeUrlPath].
  final String absoluteUrl;

  /// Optional sub-folder under the model directory where this artifact lives.
  final String relativeDir;

  /// True when [fileName] is a `.tar.bz2` archive that is extracted and then
  /// removed after verification.
  final bool isArchive;
}

class DownloadProgressSnapshot {
  const DownloadProgressSnapshot({
    required this.state,
    required this.receivedBytes,
    required this.totalBytes,
    required this.currentArtifactName,
    required this.completedFiles,
    required this.totalFiles,
    this.statusMessage,
    this.errorMessage,
  });

  final EngineReadinessState state;
  final int receivedBytes;
  final int totalBytes;
  final String currentArtifactName;
  final int completedFiles;
  final int totalFiles;
  final String? statusMessage;
  final String? errorMessage;

  double get fraction {
    if (totalBytes > 0) {
      return (receivedBytes / totalBytes).clamp(0.0, 1.0);
    }
    if (totalFiles > 0) {
      return (completedFiles / totalFiles).clamp(0.0, 1.0);
    }
    return 0.0;
  }

  static const empty = DownloadProgressSnapshot(
    state: EngineReadinessState.notDownloaded,
    receivedBytes: 0,
    totalBytes: 0,
    currentArtifactName: '',
    completedFiles: 0,
    totalFiles: 4,
  );
}

class EngineDiagnosticInfo {
  const EngineDiagnosticInfo({
    required this.modelDirectory,
    required this.nativeBridgeLoaded,
    required this.encoderLoaded,
    required this.decoderLoaded,
    required this.vocabSize,
    required this.storageBytesUsed,
    required this.modelBaseUrl,
    this.lastInferenceMs,
    this.lastTokenCount,
    this.nativeError,
  });

  final String modelDirectory;
  final bool nativeBridgeLoaded;
  final bool encoderLoaded;
  final bool decoderLoaded;
  final int vocabSize;
  final int storageBytesUsed;
  final String modelBaseUrl;
  final int? lastInferenceMs;
  final int? lastTokenCount;
  final String? nativeError;
}
