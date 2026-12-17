// models/release_notes.dart
//
// Turns a GitHub release body into the titled blocks the update sheet shows.
// Not a markdown engine: it reads the handful of shapes our releases use.
//
//   **Songs play reliably again**        ### 🎧 Playback
//   Faster recovery when a song…         - New buffer size setting
//
// Adding `<!-- important -->` anywhere marks the release as important: the
// sheet drops "Skip this version". The comment is invisible on GitHub.

class NoteLine {
  final String text;
  final bool bullet;
  const NoteLine(this.text, {this.bullet = false});
}

class ReleaseNote {
  final String? title;
  final List<NoteLine> lines;
  const ReleaseNote(this.title, this.lines);
}

final _important = RegExp(r'<!--\s*important\s*-->', caseSensitive: false);

bool isImportantRelease(String body) => _important.hasMatch(body);

List<ReleaseNote> parseReleaseNotes(String body) {
  final text = body
      .replaceAll('\r', '')
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  final lines = text.split('\n');

  final notes = <ReleaseNote>[];
  String? title;
  var keepEmpty = false;
  var current = <NoteLine>[];

  void flush() {
    // A heading with nothing under it ("## What's new" above "### Playback")
    // is only structure. A bold line on its own is a note.
    if (current.isNotEmpty || (title != null && keepEmpty)) {
      notes.add(ReleaseNote(title, current));
    }
    title = null;
    keepEmpty = false;
    current = [];
  }

  final bulletRe = RegExp(r'^\s*[-*•]\s+(.*)$');
  bool isBullet(int i) => i < lines.length && bulletRe.hasMatch(lines[i]);

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || RegExp(r'^([-*_])\1{2,}$').hasMatch(line)) continue;

    final heading = RegExp(r'^#{1,6}\s+(.*)$').firstMatch(line);
    final bold = RegExp(r'^\*\*([^*]+)\*\*:?$').firstMatch(line);
    final bullet = bulletRe.firstMatch(lines[i]);

    if (heading != null || bold != null) {
      flush();
      final t = _title((heading ?? bold)!.group(1)!);
      title = t.isEmpty ? null : t;
      keepEmpty = bold != null;
    } else if (bullet != null) {
      final t = _plain(bullet.group(1)!);
      if (t.isNotEmpty) current.add(NoteLine(t, bullet: true));
    } else if (isBullet(i + 1) && line.length <= 60 && !line.endsWith(':')) {
      // "🎨 New design" directly above a list: a heading without the #.
      flush();
      title = _title(line);
    } else {
      final t = _plain(line);
      if (t.isNotEmpty) current.add(NoteLine(t));
    }
  }
  flush();
  return notes;
}

/// Drops inline markdown, keeping the words.
String _plain(String s) => s
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!)
    .replaceAll(RegExp(r'\*\*|__|`'), '')
    .replaceAllMapped(
        RegExp(r'(^|\s)\*([^*\s][^*]*)\*'), (m) => '${m.group(1)}${m.group(2)}')
    .trim();

/// [_plain] without the leading emoji our older notes put on headings.
String _title(String s) => _plain(s)
    .replaceFirst(RegExp(r'''^[^\p{L}\p{N}"'“‘(]+''', unicode: true), '')
    .trim();
