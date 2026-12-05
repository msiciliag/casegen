import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'language.dart';

const topicNames = {
  'tech': ['Tecnología', 'Technology'],
  'business': ['Negocio', 'Business'],
  'design': ['Diseño', 'Design'],
  'society': ['Sociedad', 'Society'],
  'science': ['Ciencia', 'Science'],
  'culture': ['Cultura', 'Culture'],
};
String topicName(String key) =>
    topicNames[key]![appLanguage.value == 'en' ? 1 : 0];

/// Matches a literal topic name (without the stored @ prefix) in running text.
bool matchesKeyword(String text, String keyword) {
  final trimmed = keyword.trim();
  if (trimmed.isEmpty) return false;
  final phrase = trimmed.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');
  const separator = r'[^\p{L}\p{M}\p{N}_]';
  return RegExp(
    '(?:^|$separator)$phrase(?=\$|$separator)',
    caseSensitive: false,
    unicode: true,
  ).hasMatch(text);
}

final _topicWords = <String, RegExp>{
  'tech': RegExp(
    r'\b(software|chips?|gpu|linux|computer|programming|developer|kernel|browser|cloud|database|ai|llm|models?|code|rust|python|apple|compiler|api|github|internet|security|algorithm|server|hardware|web|protocol)\b',
  ),
  'business': RegExp(
    r'\b(sales|markets?|funding|prices?|retail|startups?|company|companies|business|firms?|revenue|bank|investment|acquisition|ads|profit|pay|fees|economics|investors?|jobs?|founders?)\b',
  ),
  'design': RegExp(
    r'\b(design|ui|ux|interface|typography|font|graphic|visual|usability|designers?|accessibility|architecture|layout|typefaces?|user experience)\b',
  ),
  'society': RegExp(
    r'\b(policy|government|public|law|privacy|rights|people|democracy|schools?|cities|housing|court|election|politic\w*|community|workers?|regulation)\b',
  ),
  'science': RegExp(
    r'\b(science|research|space|solar|study|physics|math\w*|biology|energy|health|medicine|climate|quantum|brain|researchers?|nasa|satellite|planet|chemistry)\b',
  ),
  'culture': RegExp(
    r'\b(culture|art|music|games?|gaming|films?|movies?|books?|library|history|museum|photograph\w*|novel|concert|literature|cinema|lego|writing|artists?)\b',
  ),
};
Set<String> topicTags(String text) => {
  for (final e in _topicWords.entries)
    if (e.value.hasMatch(text.toLowerCase())) e.key,
};

String _string(dynamic v, {bool empty = false}) {
  if (v is! String || (!empty && v.trim().isEmpty) || v.length > 12000)
    throw const FormatException('Text');
  return v;
}

List<String> _strings(dynamic value, int min, int max) {
  if (value is! List || value.length < min || value.length > max)
    throw const FormatException('List');
  return value.map((s) => _string(s)).toList();
}

String _link(dynamic value, {bool hn = false}) {
  final uri = Uri.tryParse(_string(value));
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (hn &&
          (uri.host != 'news.ycombinator.com' ||
              uri.path != '/item' ||
              int.tryParse(uri.queryParameters['id'] ?? '') == null)))
    throw const FormatException('URL');
  return uri.toString();
}

class RoundCopy {
  final String title, prompt, setup, reveal, debate, topic, hook;
  final List<String> clues, options;
  RoundCopy.fromJson(Map j)
    : hook = _string(j['hook'] ?? j['prompt']),
      title = _string(j['title']),
      prompt = _string(j['prompt']),
      setup = _string(j['setup']),
      reveal = _string(j['reveal'], empty: true),
      debate = _string(j['debate'], empty: true),
      topic = _string(j['topic']),
      clues = _strings(j['clues'], 0, 2),
      options = _strings(j['options'], 2, 2);
}

class RoundVoice {
  final String author, url, es, en;
  RoundVoice.fromJson(Map j)
    : author = _string(j['author']),
      url = _link(j['url'], hn: true),
      es = _string(j['es']),
      en = _string(j['en']);
  String get text => tr(es, en);
}

class CaseRound {
  final Map<String, dynamic> data;
  final String id, date, company, sourceUrl, threadUrl;
  final RoundCopy es, en;
  final List<RoundVoice> voices;
  final List<String> tags;
  CaseRound.fromJson(this.data)
    : id = _string(data['id']),
      date = _string(data['date']),
      company = _string(data['company']),
      sourceUrl = _link(data['sourceUrl']),
      threadUrl = _link(data['threadUrl'], hn: true),
      es = RoundCopy.fromJson(data['es']),
      en = RoundCopy.fromJson(data['en']),
      tags = _strings(data['tags'], 0, 6),
      voices = [for (final v in data['voices']) RoundVoice.fromJson(v)] {
    if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,100}$').hasMatch(id) ||
        DateTime.tryParse(date) == null ||
        !tags.every(topicNames.containsKey) ||
        voices.length != 2 ||
        voices.first.author == voices.last.author ||
        voices.first.url == voices.last.url ||
        voices.any((v) => v.url == threadUrl))
      throw const FormatException('Invalid round');
  }
  RoundCopy get copy => appLanguage.value == 'en' ? en : es;
}

class DebateTurn {
  final String role, text;
  const DebateTurn(this.role, this.text);

  Map<String, String> toJson() => {'role': role, 'text': text};
}

class RoundProgress {
  final int clues;
  final int? pick, replyTo;
  final String argument, reply;
  final bool locked, complete;
  final List<DebateTurn> debateTurns;
  final String debateDraft;
  final bool debatePending;
  const RoundProgress({
    this.clues = 0,
    this.pick,
    this.locked = false,
    this.argument = '',
    this.replyTo,
    this.reply = '',
    this.complete = false,
    this.debateTurns = const [],
    this.debateDraft = '',
    this.debatePending = false,
  });
  RoundProgress.fromJson(Map j)
    : clues = j['clues'],
      pick = j['pick'],
      locked = j['locked'],
      argument = j['argument'],
      replyTo = j['replyTo'],
      reply = j['reply'],
      complete = j['complete'],
      debateTurns = [
        for (final t in j['debateTurns'] as List? ?? const [])
          if (t is Map &&
              (t['role'] == 'assistant' || t['role'] == 'user') &&
              t['text'] is String &&
              (t['text'] as String).trim().isNotEmpty)
            DebateTurn(t['role'], t['text']),
      ],
      debateDraft = j['debateDraft'] as String? ?? '',
      debatePending = j['debatePending'] == true;
  Map<String, dynamic> toJson() => {
    'clues': clues,
    'pick': pick,
    'locked': locked,
    'argument': argument,
    'replyTo': replyTo,
    'reply': reply,
    'complete': complete,
    'debateTurns': [for (final turn in debateTurns) turn.toJson()],
    'debateDraft': debateDraft,
    'debatePending': debatePending,
  };
}

class RoundEdition {
  final List<CaseRound> rounds;
  final int revision;
  RoundEdition.parse(String source) : this._(jsonDecode(source));
  RoundEdition._(Map data)
    : revision = data['revision'],
      rounds = [for (final round in data['rounds']) CaseRound.fromJson(round)] {
    if (revision < 1 ||
        rounds.isEmpty ||
        rounds.length > 250 ||
        rounds.map((r) => r.id).toSet().length != rounds.length)
      throw const FormatException('Edition');
  }
}

class SavedRound {
  final CaseRound round;
  final RoundProgress progress;
  const SavedRound(this.round, this.progress);
}

class RoundStore {
  static const asset = 'editorial/rounds.json';
  static final endpoint = Uri.https(
    'raw.githubusercontent.com',
    '/msiciliag/casegen/main/$asset',
  );
  Future<Database> get _db => openDatabase(
    'casegen_forum.db',
    version: 1,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE rounds (id TEXT PRIMARY KEY, snapshot TEXT NOT NULL, progress TEXT NOT NULL, updated INTEGER NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE edition (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, source TEXT NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE settings (id INTEGER PRIMARY KEY, topics TEXT NOT NULL)',
      );
    },
  );
  Future<RoundEdition> loadEdition() async {
    final edition = RoundEdition.parse(await rootBundle.loadString(asset));
    if (!Platform.isIOS && !Platform.isAndroid) return edition;
    try {
      final rows = await (await _db).query(
        'edition',
        where: 'id=1 AND revision > ?',
        whereArgs: [edition.revision],
      );
      if (rows.isNotEmpty)
        return RoundEdition.parse(rows.single['source'] as String);
    } catch (_) {
      /* A bundled copy is always available. */
    }
    return edition;
  }

  Future<RoundEdition> refresh() async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    final String source;
    try {
      source = await (() async {
        final request = await http.getUrl(endpoint);
        request.followRedirects = false;
        final res = await request.close();
        if (res.statusCode != 200)
          throw HttpException('Edition HTTP ${res.statusCode}');
        final bytes = BytesBuilder(copy: false);
        await for (final part in res) {
          if (bytes.length + part.length > 1024 * 1024)
            throw const FormatException('Edition size');
          bytes.add(part);
        }
        return utf8.decode(bytes.takeBytes());
      })().timeout(const Duration(seconds: 9));
    } finally {
      http.close(force: true);
    }
    final remote = RoundEdition.parse(source);
    final current = await loadEdition();
    if (remote.revision <= current.revision) return current;
    await (await _db).transaction((txn) async {
      final rows = await txn.query(
        'edition',
        columns: ['revision'],
        where: 'id=1',
      );
      if (rows.isEmpty || (rows.single['revision'] as int) < remote.revision) {
        await txn.insert('edition', {
          'id': 1,
          'revision': remote.revision,
          'source': source,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    return loadEdition();
  }

  Future<Map<String, SavedRound>> saved() async {
    final rows = await (await _db).query('rounds', orderBy: 'updated DESC');
    return {
      for (final row in rows)
        row['id'] as String: SavedRound(
          CaseRound.fromJson(jsonDecode(row['snapshot'] as String)),
          RoundProgress.fromJson(jsonDecode(row['progress'] as String)),
        ),
    };
  }

  Future<void> save(CaseRound round, RoundProgress progress) async {
    await (await _db).insert('rounds', {
      'id': round.id,
      'snapshot': jsonEncode(round.data),
      'progress': jsonEncode(progress.toJson()),
      'updated': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> delete(String id) async {
    await (await _db).delete('rounds', where: 'id=?', whereArgs: [id]);
  }

  /// A reply arriving after navigation must not restore a deleted or newer game.
  Future<bool> finishPending(
    String id,
    RoundProgress pending,
    RoundProgress received,
  ) async {
    final changed = await (await _db).update(
      'rounds',
      {
        'progress': jsonEncode(received.toJson()),
        'updated': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ? AND progress = ?',
      whereArgs: [id, jsonEncode(pending.toJson())],
    );
    return changed == 1;
  }

  Future<Set<String>> interests() async {
    final rows = await (await _db).query('settings', where: 'id=1');
    return rows.isEmpty
        ? {}
        : Set<String>.from(jsonDecode(rows.single['topics'] as String));
  }

  Future<void> setInterests(Set<String> topics) async {
    await (await _db).insert('settings', {
      'id': 1,
      'topics': jsonEncode(topics.toList()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
