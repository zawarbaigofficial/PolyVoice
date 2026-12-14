import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../models/translation_models.dart';

typedef _SpCreateNative = Pointer<Void> Function(Pointer<Utf8> modelPath);
typedef _SpCreateDart = Pointer<Void> Function(Pointer<Utf8> modelPath);

typedef _SpDestroyNative = Void Function(Pointer<Void> handle);
typedef _SpDestroyDart = void Function(Pointer<Void> handle);

typedef _SpEncodeIdsNative = Int32 Function(
  Pointer<Void> handle,
  Pointer<Utf8> text,
  Pointer<Int32> outIds,
  Int32 maxLen,
);
typedef _SpEncodeIdsDart = int Function(
  Pointer<Void> handle,
  Pointer<Utf8> text,
  Pointer<Int32> outIds,
  int maxLen,
);

typedef _SpDecodeIdsNative = Pointer<Utf8> Function(
  Pointer<Void> handle,
  Pointer<Int32> ids,
  Int32 len,
);
typedef _SpDecodeIdsDart = Pointer<Utf8> Function(
  Pointer<Void> handle,
  Pointer<Int32> ids,
  int len,
);

typedef _SpPieceToIdNative = Int32 Function(
  Pointer<Void> handle,
  Pointer<Utf8> piece,
);
typedef _SpPieceToIdDart = int Function(
  Pointer<Void> handle,
  Pointer<Utf8> piece,
);

typedef _SpIdToPieceNative = Pointer<Utf8> Function(
  Pointer<Void> handle,
  Int32 id,
);
typedef _SpIdToPieceDart = Pointer<Utf8> Function(
  Pointer<Void> handle,
  int id,
);

typedef _SpVocabSizeNative = Int32 Function(Pointer<Void> handle);
typedef _SpVocabSizeDart = int Function(Pointer<Void> handle);

typedef _SpLastErrorNative = Pointer<Utf8> Function(Pointer<Void> handle);
typedef _SpLastErrorDart = Pointer<Utf8> Function(Pointer<Void> handle);

typedef _SpFreeStringNative = Void Function(Pointer<Utf8> str);
typedef _SpFreeStringDart = void Function(Pointer<Utf8> str);

/// FFI binding to the native C++ SentencePiece wrapper (`libsentencepiece_bridge.so`
/// on Android and `sentencepiece_bridge.dll` on Windows) plus M2M100 Fairseq
/// vocabulary ID mapping.
class SentencePieceFfi {
  SentencePieceFfi._({
    required DynamicLibrary library,
    required Pointer<Void> handle,
    required Map<String, int> vocabMap,
    required Map<int, String> reverseVocabMap,
  })  : _handle = handle,
        _vocabMap = vocabMap,
        _reverseVocabMap = reverseVocabMap,
        _spDestroy = library.lookupFunction<_SpDestroyNative, _SpDestroyDart>(
          'sp_destroy',
        ),
        _spEncodeIds =
            library.lookupFunction<_SpEncodeIdsNative, _SpEncodeIdsDart>(
          'sp_encode_ids',
        ),
        _spDecodeIds =
            library.lookupFunction<_SpDecodeIdsNative, _SpDecodeIdsDart>(
          'sp_decode_ids',
        ),
        _spPieceToId =
            library.lookupFunction<_SpPieceToIdNative, _SpPieceToIdDart>(
          'sp_piece_to_id',
        ),
        _spIdToPiece =
            library.lookupFunction<_SpIdToPieceNative, _SpIdToPieceDart>(
          'sp_id_to_piece',
        ),
        _spVocabSize =
            library.lookupFunction<_SpVocabSizeNative, _SpVocabSizeDart>(
          'sp_vocab_size',
        ),
        _spLastError =
            library.lookupFunction<_SpLastErrorNative, _SpLastErrorDart>(
          'sp_last_error',
        ),
        _spFreeString =
            library.lookupFunction<_SpFreeStringNative, _SpFreeStringDart>(
          'sp_free_string',
        );

  static const int bosTokenId = 0; // <s>
  static const int padTokenId = 1; // <pad>
  static const int eosTokenId = 2; // </s>
  static const int unkTokenId = 3; // <unk>
  static const int fairseqLangTokenStartId = 128004;

  final Pointer<Void> _handle;
  final Map<String, int> _vocabMap;
  final Map<int, String> _reverseVocabMap;

  final _SpDestroyDart _spDestroy;
  final _SpEncodeIdsDart _spEncodeIds;
  final _SpDecodeIdsDart _spDecodeIds;
  final _SpPieceToIdDart _spPieceToId;
  final _SpIdToPieceDart _spIdToPiece;
  final _SpVocabSizeDart _spVocabSize;
  final _SpLastErrorDart _spLastError;
  final _SpFreeStringDart _spFreeString;

  bool _disposed = false;

  static DynamicLibrary openBridgeLibrary() {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libsentencepiece_bridge.so');
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = [
        '$exeDir${Platform.pathSeparator}sentencepiece_bridge.dll',
        'sentencepiece_bridge.dll',
      ];
      Object? lastErr;
      for (final path in candidates) {
        try {
          return DynamicLibrary.open(path);
        } catch (e) {
          lastErr = e;
        }
      }
      throw StateError(
        'Could not load sentencepiece_bridge.dll. Build native/sentencepiece_bridge '
        'first. Last error: $lastErr',
      );
    }
    throw UnsupportedError(
      'PolyVoice Glass SentencePiece bridge targets Android and Windows.',
    );
  }

  static Future<SentencePieceFfi> load({
    required String sentencePieceModelPath,
    String? vocabJsonPath,
  }) async {
    final lib = openBridgeLibrary();
    final spCreate =
        lib.lookupFunction<_SpCreateNative, _SpCreateDart>('sp_create');
    final spLastError =
        lib.lookupFunction<_SpLastErrorNative, _SpLastErrorDart>('sp_last_error');

    final pathPtr = sentencePieceModelPath.toNativeUtf8();
    final Pointer<Void> handle;
    try {
      handle = spCreate(pathPtr);
    } finally {
      malloc.free(pathPtr);
    }

    if (handle == nullptr) {
      final errPtr = spLastError(nullptr);
      final errMsg =
          errPtr == nullptr ? 'Unknown native error' : errPtr.toDartString();
      throw StateError('Failed to initialize SentencePiece: $errMsg');
    }

    final vocabMap = <String, int>{};
    final reverseMap = <int, String>{};
    if (vocabJsonPath != null && File(vocabJsonPath).existsSync()) {
      try {
        final rawJson = await File(vocabJsonPath).readAsString();
        final decoded = jsonDecode(rawJson);
        if (decoded is Map<String, dynamic>) {
          for (final entry in decoded.entries) {
            final id = (entry.value as num).toInt();
            vocabMap[entry.key] = id;
            reverseMap[id] = entry.key;
          }
        }
      } catch (_) {
        // Fallback to deterministic Fairseq offset mapping if vocab.json is malformed.
      }
    }

    return SentencePieceFfi._(
      library: lib,
      handle: handle,
      vocabMap: vocabMap,
      reverseVocabMap: reverseMap,
    );
  }

  int get vocabSize {
    _ensureActive();
    if (_vocabMap.isNotEmpty) return _vocabMap.length;
    return _spVocabSize(_handle) + 1;
  }

  int getLanguageTokenId(AppLanguage language) {
    final fromVocab = _vocabMap[language.m2mToken];
    if (fromVocab != null) return fromVocab;
    return language.defaultFairseqLangId;
  }

  /// Encodes raw text into Fairseq/M2M100 encoder input IDs:
  /// `[sourceLangId, ...subwordIds, eosTokenId]`
  List<int> encodeForM2M100(String text, AppLanguage sourceLang) {
    _ensureActive();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return [getLanguageTokenId(sourceLang), eosTokenId];
    }

    final rawSpIds = encodeRawIds(trimmed);
    final fairseqIds = <int>[getLanguageTokenId(sourceLang)];
    for (final spId in rawSpIds) {
      fairseqIds.add(_spIdToFairseqId(spId));
    }
    fairseqIds.add(eosTokenId);
    return fairseqIds;
  }

  /// Decodes generated Fairseq/M2M100 token IDs back into clean Unicode text.
  String decodeFromM2M100(List<int> fairseqIds) {
    _ensureActive();
    if (fairseqIds.isEmpty) return '';

    // If vocab.json was loaded, reconstruct SentencePiece IDs directly from piece text.
    // Otherwise invert Fairseq offset (fairseqId >= 4 -> spId = fairseqId - 1).
    final rawSpIds = <int>[];
    for (final id in fairseqIds) {
      if (id == bosTokenId ||
          id == padTokenId ||
          id == eosTokenId ||
          id >= fairseqLangTokenStartId) {
        continue;
      }
      if (id == unkTokenId) {
        rawSpIds.add(0);
        continue;
      }
      if (_reverseVocabMap.isNotEmpty) {
        final piece = _reverseVocabMap[id];
        if (piece != null) {
          final spId = pieceToRawId(piece);
          if (spId >= 0) {
            rawSpIds.add(spId);
            continue;
          }
        }
      }
      rawSpIds.add(id - 1);
    }

    return decodeRawIds(rawSpIds).trim();
  }

  List<int> encodeRawIds(String text) {
    _ensureActive();
    final textPtr = text.toNativeUtf8();
    try {
      final count = _spEncodeIds(_handle, textPtr, nullptr, 0);
      if (count < 0) {
        throw StateError('SentencePiece encode failed: ${_readLastError()}');
      }
      if (count == 0) return const [];

      final outPtr = malloc<Int32>(count);
      try {
        final written = _spEncodeIds(_handle, textPtr, outPtr, count);
        if (written < 0) {
          throw StateError('SentencePiece encode failed: ${_readLastError()}');
        }
        return List<int>.generate(count, (i) => outPtr[i], growable: false);
      } finally {
        malloc.free(outPtr);
      }
    } finally {
      malloc.free(textPtr);
    }
  }

  String decodeRawIds(List<int> ids) {
    _ensureActive();
    if (ids.isEmpty) return '';

    final idsPtr = malloc<Int32>(ids.length);
    try {
      for (int i = 0; i < ids.length; i++) {
        idsPtr[i] = ids[i];
      }
      final resultPtr = _spDecodeIds(_handle, idsPtr, ids.length);
      if (resultPtr == nullptr) {
        throw StateError('SentencePiece decode failed: ${_readLastError()}');
      }
      try {
        return resultPtr.toDartString();
      } finally {
        _spFreeString(resultPtr);
      }
    } finally {
      malloc.free(idsPtr);
    }
  }

  int pieceToRawId(String piece) {
    _ensureActive();
    final ptr = piece.toNativeUtf8();
    try {
      return _spPieceToId(_handle, ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  String rawIdToPiece(int id) {
    _ensureActive();
    final ptr = _spIdToPiece(_handle, id);
    if (ptr == nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      _spFreeString(ptr);
    }
  }

  int _spIdToFairseqId(int spId) {
    if (spId == 0) return unkTokenId; // <unk>
    if (spId == 1) return bosTokenId; // <s>
    if (spId == 2) return eosTokenId; // </s>

    if (_vocabMap.isNotEmpty) {
      final piece = rawIdToPiece(spId);
      final mapped = _vocabMap[piece];
      if (mapped != null) return mapped;
    }
    return spId + 1;
  }

  String _readLastError() {
    final ptr = _spLastError(_handle);
    if (ptr == nullptr) return 'Unknown error';
    return ptr.toDartString();
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('SentencePieceFfi has already been disposed.');
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _spDestroy(_handle);
  }
}
