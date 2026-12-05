import 'dart:convert';
import 'dart:io';
import 'package:casegen/forum.dart';
import 'package:casegen/rounds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final data = File(RoundStore.asset).readAsStringSync();
  final rounds = RoundEdition.parse(data).rounds;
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
    'Completed defenses move down the edition and their original content is serializable',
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
        }, offTopic: false).last.id,
        lead.id,
      );
    },
  );
}
