import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/translation_models.dart';

class ModelPaths {
  const ModelPaths({
    required this.directory,
    required this.encoderPath,
    required this.decoderPath,
    required this.sentencePiecePath,
    required this.vocabJsonPath,
  });

  final String directory;
  final String encoderPath;
  final String decoderPath;
  final String sentencePiecePath;
  final String vocabJsonPath;

  bool get allRequiredFilesExist =>
      File(encoderPath).existsSync() &&
      File(decoderPath).existsSync() &&
      File(sentencePiecePath).existsSync();
}

/// Downloads and verifies the quantized INT8 M2M100-418M ONNX model files and
/// SentencePiece tokenizer into `getApplicationSupportDirectory()`.
///
/// Large weights are never bundled inside Flutter `assets/`.
class ModelDownloadService extends ChangeNotifier {
  ModelDownloadService({http.Client? client})
      : _client = client ?? http.Client();

  static const String defaultBaseUrl = String.fromEnvironment(
    'MODEL_BASE_URL',
    defaultValue: 'https://huggingface.co/Xenova/m2m100_418M/resolve/main',
  );

  static const String _prefBaseUrlKey = 'polyvoice_model_base_url';
  static const String _prefHashesKey = 'polyvoice_verified_hashes_v1';
  static const int _maxRetriesPerFile = 3;

  /// Artifacts required for offline M2M100-418M INT8 translation.
  ///
  /// When hosting on your own GitHub Release or Hugging Face mirror, you can
  /// populate [expectedSha256] directly or place a `checksums.json` file at
  /// `<baseUrl>/checksums.json` mapping `fileName` -> lowercase 64-hex SHA-256.
  /// Hugging Face LFS responses also provide `x-linked-etag` SHA-256 hashes.
  static const List<ModelArtifactSpec> artifacts = [
    ModelArtifactSpec(
      id: 'sentencepiece',
      displayName: 'Multilingual Tokenizer',
      fileName: 'sentencepiece.bpe.model',
      relativeUrlPath: 'sentencepiece.bpe.model',
      minExpectedBytes: 1000000, // ~2.4 MB
      expectedSha256: '',
    ),
    ModelArtifactSpec(
      id: 'vocab',
      displayName: 'Language Vocabulary Map',
      fileName: 'vocab.json',
      relativeUrlPath: 'vocab.json',
      minExpectedBytes: 500000, // ~2.6 MB
      expectedSha256: '',
      requiredForInference: false,
    ),
    ModelArtifactSpec(
      id: 'encoder',
      displayName: 'Translation Encoder (INT8)',
      fileName: 'encoder_model_quantized.onnx',
      relativeUrlPath: 'onnx/encoder_model_quantized.onnx',
      minExpectedBytes: 50000000, // >50 MB
      expectedSha256: '',
    ),
    ModelArtifactSpec(
      id: 'decoder',
      displayName: 'Translation Decoder (INT8)',
      fileName: 'decoder_model_quantized.onnx',
      relativeUrlPath: 'onnx/decoder_model_quantized.onnx',
      minExpectedBytes: 50000000, // >50 MB
      expectedSha256: '',
    ),
  ];

  final http.Client _client;

  DownloadProgressSnapshot _snapshot = DownloadProgressSnapshot.empty;
  String _baseUrl = defaultBaseUrl;
  bool _pauseRequested = false;
  bool _isRunning = false;
  StreamSubscription<List<int>>? _activeStreamSub;
  IOSink? _activeSink;

  DownloadProgressSnapshot get snapshot => _snapshot;
  String get baseUrl => _baseUrl;
  bool get isDownloading => _isRunning;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_prefBaseUrlKey);
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _baseUrl = _normalizeBaseUrl(savedUrl);
    }
    await refreshLocalStatus();
  }

  Future<void> setBaseUrl(String url) async {
    final normalized = _normalizeBaseUrl(url);
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !(uri.scheme == 'https' || uri.scheme == 'http') ||
        uri.host.isEmpty) {
      throw ArgumentError('Please enter a valid http/https model repository URL.');
    }
    _baseUrl = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefBaseUrlKey, _baseUrl);
    notifyListeners();
  }

  Future<ModelPaths> getModelPaths() async {
    final supportDir = await getApplicationSupportDirectory();
    final modelDir = Directory(
      '${supportDir.path}${Platform.pathSeparator}polyvoice_models',
    );
    if (!await modelDir.exists()) {
      await modelDir.create(recursive: true);
    }
    final sep = Platform.pathSeparator;
    return ModelPaths(
      directory: modelDir.path,
      encoderPath: '${modelDir.path}${sep}encoder_model_quantized.onnx',
      decoderPath: '${modelDir.path}${sep}decoder_model_quantized.onnx',
      sentencePiecePath: '${modelDir.path}${sep}sentencepiece.bpe.model',
      vocabJsonPath: '${modelDir.path}${sep}vocab.json',
    );
  }

  Future<int> getDownloadedBytesTotal() async {
    final paths = await getModelPaths();
    int total = 0;
    for (final spec in artifacts) {
      final f = File('${paths.directory}${Platform.pathSeparator}${spec.fileName}');
      if (await f.exists()) {
        total += await f.length();
      }
      final part = File('${f.path}.part');
      if (await part.exists()) {
        total += await part.length();
      }
    }
    return total;
  }

  Future<bool> refreshLocalStatus() async {
    final paths = await getModelPaths();
    int completed = 0;
    int totalBytes = 0;

    for (final spec in artifacts) {
      final file = File('${paths.directory}${Platform.pathSeparator}${spec.fileName}');
      if (await file.exists()) {
        final len = await file.length();
        if (len >= spec.minExpectedBytes) {
          completed++;
          totalBytes += len;
        }
      }
    }

    final requiredDone = artifacts
        .where((a) => a.requiredForInference)
        .every((a) {
      final f = File('${paths.directory}${Platform.pathSeparator}${a.fileName}');
      return f.existsSync() && f.lengthSync() >= a.minExpectedBytes;
    });

    if (!_isRunning) {
      _snapshot = DownloadProgressSnapshot(
        state: requiredDone
            ? EngineReadinessState.ready
            : EngineReadinessState.notDownloaded,
        receivedBytes: totalBytes,
        totalBytes: totalBytes,
        currentArtifactName: requiredDone ? 'Offline packs ready' : '',
        completedFiles: completed,
        totalFiles: artifacts.length,
        statusMessage: requiredDone
            ? 'Ready for offline translation'
            : 'Language pack download required once',
      );
      notifyListeners();
    }
    return requiredDone;
  }

  Future<void> pauseDownload() async {
    if (!_isRunning) return;
    _pauseRequested = true;
    await _activeStreamSub?.cancel();
    await _activeSink?.flush();
    await _activeSink?.close();
    _activeStreamSub = null;
    _activeSink = null;
  }

  Future<bool> startOrResumeDownload() async {
    if (_isRunning) return false;
    _isRunning = true;
    _pauseRequested = false;

    try {
      final paths = await getModelPaths();
      final remoteChecksums = await _fetchOptionalChecksumsManifest();
      final prefs = await SharedPreferences.getInstance();
      final verifiedHashes = _loadVerifiedHashes(prefs);

      int completedCount = 0;
      for (final spec in artifacts) {
        final targetFile =
            File('${paths.directory}${Platform.pathSeparator}${spec.fileName}');
        if (await targetFile.exists() &&
            await targetFile.length() >= spec.minExpectedBytes) {
          completedCount++;
        }
      }

      if (completedCount == artifacts.length) {
        _snapshot = DownloadProgressSnapshot(
          state: EngineReadinessState.ready,
          receivedBytes: await getDownloadedBytesTotal(),
          totalBytes: await getDownloadedBytesTotal(),
          currentArtifactName: 'All files verified',
          completedFiles: artifacts.length,
          totalFiles: artifacts.length,
          statusMessage: 'Offline pack ready',
        );
        notifyListeners();
        return true;
      }

      for (int i = 0; i < artifacts.length; i++) {
        final spec = artifacts[i];
        final targetFile =
            File('${paths.directory}${Platform.pathSeparator}${spec.fileName}');

        if (await targetFile.exists() &&
            await targetFile.length() >= spec.minExpectedBytes) {
          continue;
        }

        final expectedSha = _resolveExpectedSha256(spec, remoteChecksums);
        bool downloaded = false;
        String? lastFailure;

        for (int attempt = 1; attempt <= _maxRetriesPerFile; attempt++) {
          if (_pauseRequested) {
            _emitPaused(i);
            return false;
          }

          try {
            await _downloadSingleArtifact(
              spec: spec,
              targetFile: targetFile,
              expectedSha256: expectedSha,
              artifactIndex: i,
              attempt: attempt,
              verifiedHashes: verifiedHashes,
            );
            downloaded = true;
            break;
          } on _DownloadPausedException {
            _emitPaused(i);
            return false;
          } catch (e) {
            lastFailure = e.toString();
            // Delete corrupt partial file on checksum failure before retrying.
            if (lastFailure.contains('SHA-256')) {
              final partFile = File('${targetFile.path}.part');
              if (await partFile.exists()) {
                await partFile.delete();
              }
            }
            if (attempt < _maxRetriesPerFile) {
              await Future<void>.delayed(Duration(seconds: attempt * 2));
            }
          }
        }

        if (!downloaded) {
          if (!spec.requiredForInference) {
            // Optional metadata file failed; continue without blocking core inference.
            continue;
          }
          _snapshot = DownloadProgressSnapshot(
            state: EngineReadinessState.error,
            receivedBytes: 0,
            totalBytes: 0,
            currentArtifactName: spec.displayName,
            completedFiles: i,
            totalFiles: artifacts.length,
            errorMessage: lastFailure ?? 'Download failed after retries.',
          );
          notifyListeners();
          return false;
        }
      }

      await prefs.setString(_prefHashesKey, jsonEncode(verifiedHashes));
      await refreshLocalStatus();
      return true;
    } finally {
      _isRunning = false;
      notifyListeners();
    }
  }

  Future<void> deleteDownloadedModels() async {
    await pauseDownload();
    final paths = await getModelPaths();
    final dir = Directory(paths.directory);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefHashesKey);
    await refreshLocalStatus();
  }

  Future<void> _downloadSingleArtifact({
    required ModelArtifactSpec spec,
    required File targetFile,
    required String? expectedSha256,
    required int artifactIndex,
    required int attempt,
    required Map<String, String> verifiedHashes,
  }) async {
    final partFile = File('${targetFile.path}.part');
    int existingBytes = 0;
    if (await partFile.exists()) {
      existingBytes = await partFile.length();
    }

    final uri = _buildArtifactUri(spec.relativeUrlPath);
    final request = http.Request('GET', uri);
    request.headers['User-Agent'] = 'PolyVoiceGlass/1.0';
    if (existingBytes > 0) {
      request.headers['Range'] = 'bytes=$existingBytes-';
    }

    final response = await _client.send(request).timeout(
          const Duration(seconds: 30),
        );

    if (response.statusCode == 416) {
      // Requested range not satisfiable; restart clean.
      if (await partFile.exists()) {
        await partFile.delete();
      }
      throw const HttpException('Partial file offset invalid; retrying cleanly.');
    }

    if (response.statusCode != 200 && response.statusCode != 206) {
      throw HttpException(
        'Server returned HTTP ${response.statusCode} for ${spec.fileName}',
      );
    }

    final bool isResumed = response.statusCode == 206 && existingBytes > 0;
    if (!isResumed && existingBytes > 0) {
      existingBytes = 0;
    }

    final int contentLength = response.contentLength ?? 0;
    final int totalBytes =
        contentLength > 0 ? existingBytes + contentLength : 0;

    // Extract SHA-256 from Hugging Face `x-linked-etag` when no explicit hash is set.
    String? effectiveExpectedSha = expectedSha256;
    if (effectiveExpectedSha == null || effectiveExpectedSha.isEmpty) {
      final linkedEtag = response.headers['x-linked-etag'] ??
          response.headers['etag'] ??
          '';
      final cleaned = linkedEtag.replaceAll('"', '').trim().toLowerCase();
      if (RegExp(r'^[a-f0-9]{64}$').hasMatch(cleaned)) {
        effectiveExpectedSha = cleaned;
      }
    }

    final sink = partFile.openWrite(
      mode: isResumed ? FileMode.append : FileMode.write,
    );
    _activeSink = sink;

    int receivedBytes = existingBytes;
    DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
    final completer = Completer<void>();

    _activeStreamSub = response.stream.listen(
      (chunk) {
        if (_pauseRequested) {
          completer.completeError(const _DownloadPausedException());
          return;
        }
        sink.add(chunk);
        receivedBytes += chunk.length;

        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 120) {
          lastEmit = now;
          _snapshot = DownloadProgressSnapshot(
            state: EngineReadinessState.downloading,
            receivedBytes: receivedBytes,
            totalBytes: totalBytes,
            currentArtifactName: attempt > 1
                ? '${spec.displayName} (retry $attempt)'
                : spec.displayName,
            completedFiles: artifactIndex,
            totalFiles: artifacts.length,
            statusMessage: 'Downloading ${spec.displayName}...',
          );
          notifyListeners();
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      onError: (Object err, StackTrace st) {
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
      cancelOnError: true,
    );

    try {
      await completer.future;
      await sink.flush();
      await sink.close();
    } finally {
      _activeStreamSub = null;
      _activeSink = null;
    }

    if (_pauseRequested) {
      throw const _DownloadPausedException();
    }

    final actualLength = await partFile.length();
    if (actualLength < spec.minExpectedBytes) {
      await partFile.delete();
      throw FormatException(
        'Downloaded ${spec.fileName} is too small ($actualLength bytes).',
      );
    }

    // Stream SHA-256 verification.
    _snapshot = DownloadProgressSnapshot(
      state: EngineReadinessState.verifying,
      receivedBytes: actualLength,
      totalBytes: actualLength,
      currentArtifactName: spec.displayName,
      completedFiles: artifactIndex,
      totalFiles: artifacts.length,
      statusMessage: 'Verifying integrity of ${spec.displayName}...',
    );
    notifyListeners();

    final actualSha = await _computeFileSha256(partFile);
    if (effectiveExpectedSha != null &&
        effectiveExpectedSha.isNotEmpty &&
        actualSha != effectiveExpectedSha.toLowerCase()) {
      throw FormatException(
        'SHA-256 mismatch for ${spec.fileName}: expected $effectiveExpectedSha, got $actualSha',
      );
    }

    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await partFile.rename(targetFile.path);
    verifiedHashes[spec.fileName] = actualSha;
  }

  Future<String> _computeFileSha256(File file) async {
    final sink = _DigestSink();
    final input = sha256.startChunkedConversion(sink);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return sink.digest.toString().toLowerCase();
  }

  Future<Map<String, String>> _fetchOptionalChecksumsManifest() async {
    try {
      final uri = _buildArtifactUri('checksums.json');
      final response =
          await _client.get(uri).timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          return decoded.map(
            (key, value) => MapEntry(key, value.toString().toLowerCase()),
          );
        }
      }
    } catch (_) {
      // Optional manifest; fall back to pinned hashes or Hugging Face ETag.
    }
    return const {};
  }

  String? _resolveExpectedSha256(
    ModelArtifactSpec spec,
    Map<String, String> remoteManifest,
  ) {
    if (spec.expectedSha256.trim().isNotEmpty) {
      return spec.expectedSha256.trim().toLowerCase();
    }
    final fromManifest = remoteManifest[spec.fileName];
    if (fromManifest != null &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(fromManifest)) {
      return fromManifest;
    }
    return null;
  }

  Uri _buildArtifactUri(String relativePath) {
    final cleanedBase = _baseUrl.endsWith('/')
        ? _baseUrl.substring(0, _baseUrl.length - 1)
        : _baseUrl;
    final cleanedRel =
        relativePath.startsWith('/') ? relativePath.substring(1) : relativePath;
    return Uri.parse('$cleanedBase/$cleanedRel');
  }

  String _normalizeBaseUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Map<String, String> _loadVerifiedHashes(SharedPreferences prefs) {
    final raw = prefs.getString(_prefHashesKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  void _emitPaused(int completedFiles) {
    _snapshot = DownloadProgressSnapshot(
      state: EngineReadinessState.paused,
      receivedBytes: _snapshot.receivedBytes,
      totalBytes: _snapshot.totalBytes,
      currentArtifactName: _snapshot.currentArtifactName,
      completedFiles: completedFiles,
      totalFiles: artifacts.length,
      statusMessage: 'Download paused — tap Resume anytime',
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _activeStreamSub?.cancel();
    _activeSink?.close();
    _client.close();
    super.dispose();
  }
}

class _DownloadPausedException implements Exception {
  const _DownloadPausedException();
}

class _DigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest!;

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}
