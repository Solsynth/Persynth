import 'package:easy_localization/easy_localization.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// The colour, glyph, and copy that go with one ingest status. Status is
/// always carried by text as well as colour so it survives a colour-blind
/// reader and a greyscale screenshot.
class KnowledgeStatusTone {
  const KnowledgeStatusTone({
    required this.background,
    required this.foreground,
    required this.icon,
  });

  final Color background;
  final Color foreground;
  final IconData icon;
}

KnowledgeStatusTone knowledgeStatusTone(ColorScheme scheme, String status) {
  switch (status) {
    case 'ready':
      return KnowledgeStatusTone(
        background: scheme.primaryContainer,
        foreground: scheme.onPrimaryContainer,
        icon: Symbols.check_circle_rounded,
      );
    case 'queued':
    case 'processing':
      return KnowledgeStatusTone(
        background: scheme.secondaryContainer,
        foreground: scheme.onSecondaryContainer,
        icon: Symbols.schedule_rounded,
      );
    case 'failed':
      return KnowledgeStatusTone(
        background: scheme.errorContainer,
        foreground: scheme.onErrorContainer,
        icon: Symbols.error_rounded,
      );
    case 'duplicate':
    case 'superseded':
      return KnowledgeStatusTone(
        background: scheme.surfaceContainerHighest,
        foreground: scheme.onSurfaceVariant,
        icon: Symbols.history_rounded,
      );
    default:
      return KnowledgeStatusTone(
        background: scheme.surfaceContainerHighest,
        foreground: scheme.onSurfaceVariant,
        icon: Symbols.hourglass_empty_rounded,
      );
  }
}

String knowledgeIngestLabel(String status) {
  switch (status) {
    case 'queued':
      return 'ingestQueued'.tr();
    case 'processing':
      return 'ingestProcessing'.tr();
    case 'ready':
      return 'ingestReady'.tr();
    case 'failed':
      return 'ingestFailed'.tr();
    case 'duplicate':
      return 'ingestDuplicate'.tr();
    case 'superseded':
      return 'ingestSuperseded'.tr();
    default:
      return status;
  }
}

String knowledgeSourceTypeLabel(String sourceType) {
  switch (sourceType.trim().toLowerCase()) {
    case 'markdown':
      return 'sourceTypeMarkdown'.tr();
    case 'text':
      return 'sourceTypeText'.tr();
    case 'code':
      return 'sourceTypeCode'.tr();
    case 'image':
      return 'sourceTypeImage'.tr();
    default:
      return sourceType.isEmpty ? '—' : sourceType;
  }
}

String knowledgeOriginLabel(String origin) => origin == 'vitepress'
    ? 'sourceOriginVitepress'.tr()
    : 'sourceOriginDrive'.tr();

/// A short public URL for a citation line: the host matters more than the
/// full path when the row is narrow, and the path is kept when the host is
/// the only thing there.
String knowledgeDisplayUrl(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return '';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return text;
  final path = uri.path == '/' ? '' : uri.path;
  return '${uri.host}$path';
}

String formatKnowledgeBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = -1;
  do {
    value /= 1024;
    unit++;
  } while (value >= 1024 && unit < units.length - 1);
  final digits = value >= 10 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// MIME used when uploading a local file to Drive. Markdown, text, and images
/// are the formats ingestion understands; other types are still sent so the
/// server can report a clear unsupported-type error instead of a corrupt
/// upload.
String? knowledgeContentTypeForExtension(String? extension) {
  switch (extension?.toLowerCase()) {
    case 'md':
    case 'markdown':
      return 'text/markdown';
    case 'txt':
    case 'log':
    case 'csv':
    case 'yaml':
    case 'yml':
    case 'toml':
    case 'json':
    case 'go':
    case 'py':
    case 'js':
    case 'ts':
    case 'tsx':
    case 'jsx':
    case 'rs':
    case 'java':
    case 'kt':
    case 'c':
    case 'h':
    case 'cpp':
    case 'cs':
    case 'rb':
    case 'php':
    case 'sh':
    case 'sql':
    case 'html':
    case 'css':
      return 'text/plain';
    case 'png':
      return 'image/png';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'avif':
      return 'image/avif';
    case 'bmp':
      return 'image/bmp';
    case 'tif':
    case 'tiff':
      return 'image/tiff';
    case 'heic':
      return 'image/heic';
    case 'heif':
      return 'image/heif';
    case 'svg':
      return 'image/svg+xml';
    default:
      return null;
  }
}

IconData knowledgeDriveFileIcon(String mimeType) {
  final mime = mimeType.toLowerCase();
  if (mime.startsWith('image/')) return Symbols.image_rounded;
  if (mime.contains('markdown') || mime.startsWith('text/')) {
    return Symbols.description_rounded;
  }
  if (mime.contains('json') ||
      mime.contains('javascript') ||
      mime.contains('xml') ||
      mime.contains('code')) {
    return Symbols.code_rounded;
  }
  return Symbols.article_rounded;
}
