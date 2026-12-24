/// What a Lumix camera lists over UPnP, and what the importer reports.
library;

/// One file on the camera's card, as its media server lists it.
class LumixItem {
  /// The server's object id. Stable for a file while it stays on the card.
  final String id;

  /// File name on the card, for example `P1000123.JPG`.
  final String title;

  /// `image`, `video` or `other`, from the UPnP class.
  final String kind;

  /// The full-size file.
  final Uri original;

  /// Its size in bytes, when the server says (0 when it does not).
  final int size;

  /// MIME type of [original], for example `image/jpeg`.
  final String mime;

  /// A small preview, when the server offers one.
  final Uri? thumbnail;

  /// A screen-sized copy (a Lumix calls it `DL…`), for looking at a photo
  /// without fetching the original.
  final Uri? preview;

  /// When the picture was taken, as the server says it (`dc:date`).
  final DateTime? taken;

  const LumixItem({
    required this.id,
    required this.title,
    required this.kind,
    required this.original,
    required this.size,
    required this.mime,
    this.thumbnail,
    this.preview,
    this.taken,
  });

  /// The key the importer remembers a file by: the name and the size, so a
  /// card that was formatted and reuses a name is not mistaken for a copy.
  String get ledgerKey => '$title|$size';

  bool get isRaw => title.toUpperCase().endsWith('.RW2');

  /// What to show full screen: the screen copy, else the original when it
  /// is a JPEG, else the thumbnail.
  Uri? get viewable => preview ?? (kind == 'image' && !isRaw ? original : thumbnail);

  @override
  String toString() => 'LumixItem($title, $kind, $size B)';
}

/// Raised when the camera answers with something other than `ok`.
class LumixException implements Exception {
  final String message;
  LumixException(this.message);
  @override
  String toString() => 'LumixException: $message';
}
