import 'dart:convert';
import 'dart:io';
import 'package:casegen/forum.dart';
import 'package:casegen/radar_data.dart';
import 'package:casegen/rounds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final data = File(RoundStore.asset).readAsStringSync();
  final rounds = RoundEdition.parse(data).rounds;
  test('Old defenses reopen and the new exchange survives a restart', () {
    final old = {
      'clues': 1,
      'pick': 0,
      'replyTo': 1,
      'argument': 'Improve the client',
      'reply': 'What is missing from Gmail?',
      'locked': true,
      'complete': true,
    };
    final previous = RoundProgress.fromJson(old);
    expect(previous.reply, old['reply']);
    expect(previous.debateTurns, isEmpty);
    expect(previous.debateDraft, isEmpty);
    expect(previous.debatePending, isFalse);
    final extended = RoundProgress.fromJson({
      ...old,
      'debateTurns': [
        {'role': 'assistant', 'text': 'What would you test first?'},
        {'role': 'user', 'text': 'I would test the filters.'},
      ],
      'debateDraft': 'Start with existing users.',
      'debatePending': true,
    });
    final reopened = RoundProgress.fromJson(
      jsonDecode(jsonEncode(extended.toJson())),
    );
    expect(reopened.debateTurns.map((t) => t.role), ['assistant', 'user']);
    expect(reopened.debateTurns.last.text, 'I would test the filters.');
    expect(reopened.debateDraft, extended.debateDraft);
    expect(reopened.debatePending, isTrue);
    expect(reopened.reply, previous.reply);
  });
  test('Custom topics match whole Unicode phrases and literal punctuation', () {
    final story = RadarStory.parse({
      'id': 42,
      'type': 'story',
      'time': 100,
      'title': 'Una familia juega a LEGO. C++, .NET y Óptica  cuántica.',
    })!;
    for (final term in ['@go', '@ia', '@NETO', '@ptica', '@cuántic', '@']) {
      expect(radarMatches(story, {term}), isFalse, reason: term);
    }
    for (final term in ['@c++', '@.net', '@ÓPTICA cuántica']) {
      expect(radarMatches(story, {term}), isTrue, reason: term);
    }
    expect(matchesKeyword('Aprender (Go).', 'go'), isTrue);
    expect(matchesKeyword('XNET', '.NET'), isFalse);
    expect(matchesKeyword('C y C#', 'C++'), isFalse);
    expect(matchesKeyword('e\u0301xito', 'e'), isFalse);
  });
  test(
    'The curated edition has two individually attributed participants in each bilingual debate',
    () {
      expect(rounds.length, greaterThanOrEqualTo(6));
      for (final r in rounds) {
        expect(r.en.title, isNot(r.es.title));
        expect(r.en.options.length, 2);
        expect(r.es.options.length, 2);
        expect(r.tags, isNotEmpty);
        expect(r.voices.map((v) => v.url).toSet().length, 2);
      }
      final bad = jsonDecode(data);
      bad['rounds'][0]['voices'][0]['url'] = bad['rounds'][0]['threadUrl'];
      expect(() => RoundEdition.parse(jsonEncode(bad)), throwsFormatException);
    },
  );
  test('A followed subject selects real matches and Offtopic is disjoint', () {
    final mine = selectRounds(rounds, {'tech'}, {}, offTopic: false);
    final elsewhere = selectRounds(rounds, {'tech'}, {}, offTopic: true);
    expect(mine, isNotEmpty);
    expect(elsewhere, isNotEmpty);
    expect(mine.every((r) => r.tags.contains('tech')), isTrue);
    expect({...mine, ...elsewhere}, hasLength(rounds.length));
    expect(
      selectRounds(rounds, {'@thunderbird'}, {}, offTopic: false).first.company,
      'Thunderbird',
    );
    expect(
      selectRounds(
        rounds,
        {'@unlikely-term-that-is-absent'},
        {},
        offTopic: false,
      ),
      isEmpty,
    );
  });
  test(
    'Completed defenses leave the feed and their original content is serializable',
    () {
      final lead = selectRounds(rounds, {}, {}, offTopic: false).first;
      const p = RoundProgress(
        pick: 2,
        argument: 'Use a mixed model',
        locked: true,
        replyTo: 0,
        reply: 'A pilot first',
        complete: true,
      );
      expect(
        RoundProgress.fromJson(jsonDecode(jsonEncode(p.toJson()))).reply,
        p.reply,
      );
      expect(
        CaseRound.fromJson(jsonDecode(jsonEncode(lead.data))).voices.first.url,
        lead.voices.first.url,
      );
      expect(
        selectRounds(rounds, {}, {
          lead.id: SavedRound(lead, p),
        }, offTopic: false).map((r) => r.id),
        isNot(contains(lead.id)),
      );
      final live = CaseRound.fromJson({...lead.data, 'id': 'hn-123'});
      final saved = {live.id: SavedRound(live, p)};
      expect(selectRounds([lead], {}, saved, offTopic: false), isEmpty);
      expect(saved[live.id]!.progress.reply, p.reply);
      expect(
        selectRounds(
          [lead],
          {},
          {live.id: SavedRound(live, const RoundProgress(pick: 0))},
          offTopic: false,
        ),
        [lead],
      );
    },
  );
}
