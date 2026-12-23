import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

class VideoThumbnailCache {
  VideoThumbnailCache._();

  static final VideoThumbnailCache instance = VideoThumbnailCache._();

  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};
  final Queue<_VideoThumbnailJob> _queue = Queue<_VideoThumbnailJob>();
  int _running = 0;

  // Жёстко ограничиваем параллелизм, чтобы не лагало при скролле.
  final int maxConcurrentJobs = 2;

  /// Возвращает путь к thumbnail-файлу (jpg/webp), создавая его при необходимости.
  /// - videoPath: полный путь к видео на диске
  /// - timeMs: с какого момента брать кадр (например 500 или 1000)
  Future<String?> getOrCreate({
    required String videoPath,
    int timeMs = 800,
    int maxWidth = 360,
    int quality = 75,
    ImageFormat format = ImageFormat.JPEG,
  }) async {
    final file = File(videoPath);
    if (!await file.exists()) return null;

    final stat = await file.stat();
    final key = _buildKey(
        videoPath,
        stat.size,
        stat.modified.millisecondsSinceEpoch,
        timeMs,
        maxWidth,
        quality,
        format);

    // Если thumbnail уже существует — отдаём сразу
    final outPath = await _expectedOutputPath(key, format);
    final cachedFile = File(outPath);
    if (await _isUsableThumbnail(cachedFile)) return outPath;
    if (await cachedFile.exists()) await cachedFile.delete();

    // Если уже генерируем — возвращаем тот же Future
    final existing = _inFlight[key];
    if (existing != null) return existing;

    // Иначе ставим в очередь
    final completer = Completer<String?>();
    _inFlight[key] = completer.future;

    _queue.add(
      _VideoThumbnailJob(
        key: key,
        run: () async {
          final result = await _generateThumbnail(
            videoPath: videoPath,
            outPath: outPath,
            timeMs: timeMs,
            maxWidth: maxWidth,
            quality: quality,
            format: format,
          );
          return result;
        },
        completer: completer,
      ),
    );
    _pumpQueue();

    return completer.future;
  }

  void _pumpQueue() {
    while (_running < maxConcurrentJobs && _queue.isNotEmpty) {
      final job = _queue.removeFirst();
      _running++;
      unawaited(_runJob(job));
    }
  }

  Future<void> _runJob(_VideoThumbnailJob job) async {
    try {
      final result = await job.run();
      if (!job.completer.isCompleted) job.completer.complete(result);
    } catch (_) {
      if (!job.completer.isCompleted) job.completer.complete(null);
    } finally {
      _inFlight.remove(job.key);
      _running--;
      _pumpQueue();
    }
  }

  String _buildKey(
    String videoPath,
    int size,
    int modifiedMs,
    int timeMs,
    int maxWidth,
    int quality,
    ImageFormat format,
  ) {
    final raw =
        '$videoPath|$size|$modifiedMs|$timeMs|$maxWidth|$quality|${format.name}';
    return md5.convert(raw.codeUnits).toString();
  }

  Future<String> _expectedOutputPath(String key, ImageFormat format) async {
    final dir = await getTemporaryDirectory();
    final sub = Directory(p.join(dir.path, 'refma_video_thumbs'));
    if (!await sub.exists()) {
      await sub.create(recursive: true);
    }
    final ext = _ext(format);
    return p.join(sub.path, '$key.$ext');
  }

  String _ext(ImageFormat f) {
    switch (f) {
      case ImageFormat.PNG:
        return 'png';
      case ImageFormat.WEBP:
        return 'webp';
      case ImageFormat.JPEG:
        return 'jpg';
    }
  }

  Future<String?> _generateThumbnail({
    required String videoPath,
    required String outPath,
    required int timeMs,
    required int maxWidth,
    required int quality,
    required ImageFormat format,
  }) async {
    final outFile = File(outPath);
    if (await _isUsableThumbnail(outFile)) return outPath;
    if (await outFile.exists()) await outFile.delete();

    return runVideoThumbnailFallback(
      primary: () async {
        final generated = await VideoThumbnail.thumbnailFile(
          video: videoPath,
          thumbnailPath: p.dirname(outPath),
          imageFormat: format,
          maxWidth: maxWidth,
          quality: quality,
          timeMs: timeMs,
        );

        // video_thumbnail может вернуть путь в той же папке, но имя может
        // отличаться.
        if (generated != null && generated != outPath) {
          final generatedFile = File(generated);
          if (await generatedFile.exists()) {
            await generatedFile.copy(outPath);
          }
        }

        final output = File(outPath);
        return await output.exists() && await output.length() > 0
            ? outPath
            : null;
      },
      // Some macOS MOV/codecs fail in video_thumbnail with AVFoundation
      // errors such as -11800. FFmpegKit ships with the app already, so use it
      // after both a null result and an exception from the native decoder.
      fallback: () => _generateThumbnailWithFfmpeg(
        videoPath: videoPath,
        outPath: outPath,
        timeMs: timeMs,
        maxWidth: maxWidth,
        quality: quality,
        format: format,
      ),
    );
  }

  Future<String?> _generateThumbnailWithFfmpeg({
    required String videoPath,
    required String outPath,
    required int timeMs,
    required int maxWidth,
    required int quality,
    required ImageFormat format,
  }) async {
    final arguments = <String>[
      '-y',
      '-ss',
      (timeMs / 1000).toStringAsFixed(3),
      '-i',
      videoPath,
      '-frames:v',
      '1',
      '-vf',
      'scale=$maxWidth:-2:force_original_aspect_ratio=decrease',
    ];
    if (format == ImageFormat.JPEG) {
      final qScale =
          (31 - quality.clamp(0, 100) * 29 / 100).round().clamp(2, 31);
      arguments.addAll(['-q:v', '$qScale']);
    }
    arguments.add(outPath);

    final session = await FFmpegKit.executeWithArguments(arguments);
    final returnCode = await session.getReturnCode();
    if (!ReturnCode.isSuccess(returnCode)) return null;
    final output = File(outPath);
    return await output.exists() && await output.length() > 0 ? outPath : null;
  }
}

Future<bool> _isUsableThumbnail(File file) async {
  return await file.exists() && await file.length() > 0;
}

@visibleForTesting
Future<T?> runVideoThumbnailFallback<T>({
  required Future<T?> Function() primary,
  required Future<T?> Function() fallback,
}) async {
  try {
    final result = await primary();
    if (result != null) return result;
  } catch (_) {
    // A native decoder exception is a recoverable miss. In particular,
    // AVFoundation reports some otherwise FFmpeg-readable MOV files as -11800.
  }
  return fallback();
}

class _VideoThumbnailJob {
  final String key;
  final Future<String?> Function() run;
  final Completer<String?> completer;

  const _VideoThumbnailJob({
    required this.key,
    required this.run,
    required this.completer,
  });
}
