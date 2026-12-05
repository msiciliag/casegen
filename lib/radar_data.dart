import 'dart:async';
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import 'cases.dart';
import 'rounds.dart';

Uri _thread(int id) =>
    Uri.https('news.ycombinator.com', '/item', {'id': '$id'});

String _headline(String text) =>
    html.parseFragment(text, container: 'textarea').text!.trim();

String _plainText(String markup) {
  final fragment = html.parseFragment(markup);
  for (final tag in fragment.querySelectorAll('script,style,noscript')) {
    tag.remove();
  }
  for (final tag in fragment.querySelectorAll('p,br,pre,li,blockquote')) {
    tag.parentNode?.insertBefore(dom.Text('\n'), tag);
  }
  return fragment.text!
      .replaceAll(RegExp(r'[\t\r ]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n'), '\n\n')
      .trim();
}

String _excerpt(String value, int max) {
  if (value.runes.length <= max) return value;
  final start = String.fromCharCodes(value.runes.take(max));
  final cut = start.lastIndexOf(' ');
  return '${cut < max ~/ 2 ? start : start.substring(0, cut)}…';
}

Uri? _article(dynamic url) {
  final uri = url is String ? Uri.tryParse(url) : null;
  return uri != null &&
          {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

List<int> _ids(dynamic value, int limit) => value is List
    ? value.whereType<int>().where((x) => x > 0).toSet().take(limit).toList()
    : [];

bool _visible(dynamic item, String type) =>
    item is Map &&
    item['type'] == type &&
    item['id'] is int &&
    item['id'] > 0 &&
    item['deleted'] != true &&
    item['dead'] != true;

class RadarStory {
  // Retain original markup for correct entity decoding on every cache read.
  final Map<String, dynamic> raw;
  final String title, text;
  final Uri? article;
  RadarStory._(this.raw, this.title, this.text, this.article);
  int get id => raw['id'];
  int? get points => raw['score'];
  int? get comments => raw['descendants'];
  DateTime get date =>
      DateTime.fromMillisecondsSinceEpoch(raw['time'] * 1000, isUtc: true);
  List<int> get kids => List<int>.from(raw['kids']);
  Uri get thread => _thread(id);
  String get domain =>
      article?.host.replaceFirst(RegExp(r'^www\.'), '') ?? 'Hacker News';
  Set<String> get tags => topicTags('$title $domain $text').toSet();
  bool matchesTerm(String term) => matchesKeyword('$title $domain $text', term);

  static RadarStory? parse(dynamic item) {
    if (!_visible(item, 'story') ||
        item['title'] is! String ||
        item['time'] is! int ||
        item['time'] < 1 ||
        item['time'] > 253402300799)
      return null;
    final String headline = item['title'];
    final title = _headline(headline);
    if (title.isEmpty) return null;
    final source = item['text'] is String ? item['text'] as String : '';
    final url = _article(item['url']);
    return RadarStory._(
      {
        'id': item['id'],
        'time': item['time'],
        'type': 'story',
        'title': headline,
        'score': item['score'] is int && item['score'] >= 0
            ? item['score']
            : null,
        'descendants': item['descendants'] is int && item['descendants'] >= 0
            ? item['descendants']
            : null,
        'text': source,
        'url': url?.toString(),
        'kids': _ids(item['kids'], 12),
      },
      title,
      _plainText(source),
      url,
    );
  }
}

class RadarComment {
  final int id;
  final String by, text;
  const RadarComment(this.id, this.by, this.text);
  Uri get link => _thread(id);
}

typedef RadarEdition = ({DateTime fetched, List<RadarStory> stories});
typedef VoiceEvidence = ({String text, bool isOriginal});

class RadarApi {
  final http.Client Function()? createClient;
  const RadarApi({this.createClient});

  Future<dynamic> _get(http.Client client, String path) =>
      _json(client, Uri.https('hacker-news.firebaseio.com', '/v0/$path.json'));

  Future<dynamic> _json(http.Client client, Uri uri) async {
    final req = http.Request('GET', uri)..followRedirects = false;
    final response = await client.send(req);
    if (response.statusCode != 200) throw const FormatException('HN response');
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 256 * 1024)
        throw const FormatException('HN size');
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  Future<T> _using<T>(
    Future<T> Function(http.Client) work, {
    Duration timeout = const Duration(seconds: 18),
  }) async {
    final client = createClient?.call() ?? http.Client();
    try {
      return await work(client).timeout(timeout);
    } finally {
      client.close();
    }
  }

  /// Provides the selected author's words, or the localized editorial paraphrase.
  Future<VoiceEvidence> voiceEvidence(
    CaseRound round,
    int voiceIndex, {
    required String language,
  }) async {
    final voice = round.voices[voiceIndex];
    final threadId = int.parse(
      Uri.parse(round.threadUrl).queryParameters['id']!,
    );
    final commentId = int.parse(Uri.parse(voice.url).queryParameters['id']!);
    final fallback = (
      text: language == 'en' ? voice.en : voice.es,
      isOriginal: false,
    );
    if (commentId <= 0 || threadId <= 0 || commentId == threadId)
      return fallback;
    if (round.id == 'hn-$threadId' && voice.en == voice.es) {
      // The live edition captured this excerpt with its author and thread.
      return (text: voice.en, isOriginal: true);
    }
    try {
      final original = await _using((client) async {
        var id = commentId;
        final seen = <int>{};
        String? words;
        while (id > 0 && seen.length < 32 && seen.add(id)) {
          final item = await _get(client, 'item/$id');
          if (item is! Map || item['id'] is! int || item['id'] != id)
            return null;
          if (id == threadId) return _visible(item, 'story') ? words : null;
          if (item['type'] != 'comment' || item['parent'] is! int) return null;
          if (id == commentId) {
            if (!_visible(item, 'comment') ||
                item['by'] != voice.author ||
                item['text'] is! String)
              return null;
            final body = _plainText(item['text']);
            if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(body) ||
                const {'[deleted]', '[dead]', '[flagged]'}.contains(body))
              return null;
            words = _excerpt(body, 4000);
          }
          id = item['parent'] as int;
        }
        return null;
      }, timeout: const Duration(seconds: 6));
      if (original != null) return (text: original, isOriginal: true);
    } on Exception {
      // Network failures and malformed responses leave the saved copy usable.
    }
    return fallback;
  }

  Future<({List<RadarStory> stories, bool partial})> _stories(
    http.Client client,
    List<int> ids,
    int max, {
    bool allowPartial = false,
    bool Function(RadarStory)? accept,
  }) async {
    final stories = <RadarStory>[];
    var failures = 0;
    for (
      var start = 0;
      start < ids.length && stories.length < max;
      start += 6
    ) {
      final group = await Future.wait(
        ids.skip(start).take(6).map((id) async {
          try {
            final story = RadarStory.parse(await _get(client, 'item/$id'));
            return story?.id == id ? story : null;
          } catch (_) {
            if (!allowPartial) rethrow;
            failures++;
            return null;
          }
        }),
      );
      final valid = group.whereType<RadarStory>();
      stories.addAll(accept == null ? valid : valid.where(accept));
    }
    if (failures != 0 && stories.isEmpty)
      throw const FormatException('HN search items unavailable');
    return (stories: stories.take(max).toList(), partial: failures > 0);
  }

  Future<RadarEdition> fetch() => _using((client) async {
    final fetched = DateTime.now().toUtc();
    final ids = _ids(await _get(client, 'beststories'), 48);
    final result = await _stories(client, ids, 30);
    if (result.stories.isEmpty) throw const FormatException('HN empty edition');
    return (fetched: fetched, stories: result.stories);
  });

  Future<({RadarEdition edition, bool partial})> search(String term) => _using((
    client,
  ) async {
    final fetched = DateTime.now().toUtc();
    final response = await _json(
      client,
      Uri.https('hn.algolia.com', '/api/v1/search', {
        'query': term,
        'tags': 'story',
        'numericFilters': 'num_comments>1',
        'queryType': 'prefixNone',
        'typoTolerance': 'false',
        'hitsPerPage': '48',
        'attributesToRetrieve': 'objectID,title,url',
        'attributesToSnippet': 'story_text:40',
        'attributesToHighlight': 'objectID',
      }),
    );
    if (response is! Map || response['hits'] is! List)
      throw const FormatException('HN search results');
    final ids = <int>{};
    for (final hit in (response['hits'] as List).whereType<Map>()) {
      final id = int.tryParse(hit['objectID'].toString());
      if (id == null || id < 1 || hit['title'] is! String) continue;
      final title = _headline(hit['title']);
      final host = _article(hit['url'])?.host ?? '';
      final snippet = hit['_snippetResult'];
      final field = snippet is Map ? snippet['story_text'] : null;
      final text = field is Map && field['value'] is String
          ? _plainText(field['value'])
          : '';
      if (matchesKeyword('$title $host $text', term)) ids.add(id);
      if (ids.length == 24) break;
    }
    final result = await _stories(
      client,
      ids.toList(),
      12,
      allowPartial: true,
      accept: (story) =>
          (story.comments ?? story.kids.length) >= 2 && story.matchesTerm(term),
    );
    return (
      edition: (fetched: fetched, stories: result.stories),
      partial: result.partial,
    );
  });

  Future<List<RadarComment>> comments(RadarStory story) => _using((
    client,
  ) async {
    final found = <RadarComment>[];
    final authors = <String>{};
    final texts = <String>{};
    final kids = story.kids;
    for (var i = 0; i < kids.length && found.length < 2; i += 4) {
      final batch = await Future.wait(
        kids.skip(i).take(4).map((id) async {
          final item = await _get(client, 'item/$id');
          if (!_visible(item, 'comment') ||
              item['id'] != id ||
              item['parent'] != story.id ||
              item['by'] is! String ||
              item['text'] is! String)
            return null;
          final by = (item['by'] as String).trim();
          final body = _plainText(item['text']);
          if (by.isEmpty || by == '[deleted]' || body.length < 35) return null;
          return RadarComment(id, by, _excerpt(body, 550));
        }),
      );
      for (final comment in batch.whereType<RadarComment>()) {
        if (authors.contains(comment.by.toLowerCase()) ||
            texts.contains(comment.text))
          continue;
        authors.add(comment.by.toLowerCase());
        texts.add(comment.text);
        found.add(comment);
        if (found.length == 2) break;
      }
    }
    return found;
  });
}

class RadarCache {
  const RadarCache();
  Future<Database> _db() async {
    final db = await History().open();
    await db.execute(
      'CREATE TABLE IF NOT EXISTS hn_lists '
      '(id TEXT PRIMARY KEY, fetched INTEGER NOT NULL, items TEXT NOT NULL)',
    );
    return db;
  }

  Future<RadarEdition?> read({String key = 'best'}) async {
    final rows = await (await _db()).query(
      'hn_lists',
      where: 'id = ?',
      whereArgs: [key],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final stories = (jsonDecode(row['items'] as String) as List)
        .map(RadarStory.parse)
        .whereType<RadarStory>()
        .toList();
    return (
      fetched: DateTime.fromMillisecondsSinceEpoch(
        row['fetched'] as int,
        isUtc: true,
      ),
      stories: stories,
    );
  }

  Future<void> save(RadarEdition edition, {String key = 'best'}) async {
    final db = await _db();
    final time = edition.fetched.millisecondsSinceEpoch;
    await db.rawInsert(
      'INSERT OR REPLACE INTO hn_lists (id, fetched, items) '
      'SELECT ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM hn_lists WHERE id = ? AND fetched > ?)',
      [
        key,
        time,
        jsonEncode(edition.stories.map((s) => s.raw).toList()),
        key,
        time,
      ],
    );
  }
}

bool radarMatches(RadarStory story, Set<String> interests) {
  final tags = story.tags;
  return interests.any(
    (term) => term.startsWith('@')
        ? story.matchesTerm(term.substring(1))
        : tags.contains(term),
  );
}

Iterable<RadarStory> radarSelection(
  List<RadarStory> stories,
  Set<String> interests, {
  required bool offTopic,
}) {
  if (interests.isNotEmpty)
    return stories.where((s) => radarMatches(s, interests) != offTopic);
  if (!offTopic) return stories;
  return stories.where(
    (s) =>
        s.tags.any({'culture', 'science', 'society'}.contains) ||
        s.title.startsWith('Ask HN:') ||
        s.title.startsWith('Show HN:') ||
        s.tags.isEmpty,
  );
}

CaseRound radarRound(RadarStory story, List<RadarComment> comments) {
  if (comments.length != 2 ||
      comments[0].by.toLowerCase() == comments[1].by.toLowerCase() ||
      comments[0].id == comments[1].id)
    throw const FormatException('Two independent replies required');
  final science = story.tags.contains('science');
  final source = story.article?.scheme == 'https'
      ? story.article!
      : story.thread;
  Map<String, dynamic> copy(bool es) => {
    'title': story.title,
    'prompt': science
        ? (es
              ? 'Al leer el estudio y su debate, ¿qué harías tú y qué evidencia respalda tu decisión?'
              : 'After reading the study and its discussion, what would you do and what evidence supports your decision?')
        : (es
              ? '¿Qué harías tú a partir de este hilo y qué razón darías?'
              : 'What would you do after reading this thread, and why?'),
    'setup': story.text.isNotEmpty
        ? _excerpt(story.text, 900)
        : es
        ? 'La publicación de ${story.domain} abrió un debate en Hacker News. Puedes tomar una de las observaciones como punto de partida o formular tu propia postura.'
        : 'A post from ${story.domain} opened a discussion on Hacker News. Start from one of the observations or make your own case.',
    'clues': <String>[],
    'options': [
      for (final comment in comments)
        es
            ? 'Partir de la observación de @${comment.by}'
            : 'Start from @${comment.by}’s observation',
    ],
    'reveal': '',
    'debate': es
        ? 'Dos respuestas del hilo, en su idioma original.'
        : 'Two replies from the thread, in their original wording.',
    'topic': 'Hacker News',
  };
  return CaseRound.fromJson({
    'id': 'hn-${story.id}',
    'date': story.date.toIso8601String().substring(0, 10),
    'company': story.domain,
    'sourceUrl': source.toString(),
    'threadUrl': story.thread.toString(),
    'tags': story.tags.toList(),
    'es': copy(true),
    'en': copy(false),
    'voices': [
      for (final c in comments)
        {'author': c.by, 'url': c.link.toString(), 'es': c.text, 'en': c.text},
    ],
  });
}
