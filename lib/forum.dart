import 'dart:async';
import 'package:flutter/material.dart';
import 'ai.dart';
import 'archive.dart';
import 'language.dart';
import 'radar.dart';
import 'round_player.dart';
import 'rounds.dart';

const _ink = Color(0xff191915),
    _paper = Color(0xfff5f2ea),
    _orange = Color(0xffff520d),
    _rule = Color(0xffd5d0c3);
const _headline = TextStyle(
  fontFamily: 'Newsreader',
  fontWeight: FontWeight.w600,
  fontSize: 38,
  height: 1.04,
  letterSpacing: -1.35,
  color: _ink,
);
const _meta = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: Color(0xff555449),
);
String interestLabel(String id) =>
    id.startsWith('@') ? id.substring(1) : topicName(id);

/// Chosen topics take priority. Past defenses break ties between matching stories.
List<CaseRound> selectRounds(
  List<CaseRound> rounds,
  Set<String> interests,
  Map<String, SavedRound> saved, {
  required bool offTopic,
}) {
  final affinity = <String, int>{};
  final completedThreads = <String>{};
  for (final s in saved.values.where((s) => s.progress.locked)) {
    if (s.progress.complete) completedThreads.add(s.round.threadUrl);
    for (final tag in s.round.tags) {
      affinity.update(tag, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  int overlap(CaseRound r) {
    final text =
        '${r.company} ${r.es.title} ${r.en.title} ${r.es.setup} ${r.en.setup}';
    return interests
        .where(
          (i) => i.startsWith('@')
              ? matchesKeyword(text, i.substring(1))
              : r.tags.contains(i),
        )
        .length;
  }

  int rank(CaseRound r) =>
      overlap(r) * 100 +
      r.tags.fold(0, (int acc, t) => acc + (affinity[t] ?? 0).clamp(0, 6));
  final list = rounds.where((r) {
    if (saved[r.id]?.progress.complete == true ||
        completedThreads.contains(r.threadUrl))
      return false;
    if (interests.isEmpty)
      return !offTopic ||
          r.tags.any(
            (t) => const ['science', 'culture', 'society'].contains(t),
          );
    return offTopic ? overlap(r) == 0 : overlap(r) > 0;
  }).toList();
  list.sort((a, b) {
    final cmp = rank(b).compareTo(rank(a));
    return cmp == 0 ? b.date.compareTo(a.date) : cmp;
  });
  return list;
}

class Forum extends StatefulWidget {
  final RoundStore? store;
  const Forum({super.key, this.store});
  @override
  State<Forum> createState() => _ForumState();
}

class _ForumState extends State<Forum> {
  late final store = widget.store ?? RoundStore();
  RoundEdition? edition;
  Map<String, SavedRound> saved = {};
  Set<String> interests = {};
  int tab = 0;
  final expandedTabs = <bool>{};
  bool failed = false, refreshing = false, storageIssue = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final loaded = await store.loadEdition();
      try {
        saved = await store.saved();
        interests = await store.interests();
        storageIssue = false;
      } catch (_) {
        storageIssue = true;
      }
      if (!mounted) return;
      setState(() {
        edition = loaded;
        failed = false;
      });
      unawaited(refresh());
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void notice(String t) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> refresh({bool manual = false}) async {
    if (refreshing) return;
    refreshing = true;
    try {
      final next = await store.refresh();
      if (mounted) setState(() => edition = next);
    } catch (_) {
      if (manual)
        notice(
          tr(
            'Sin conexión con la edición. Puedes jugar los casos guardados.',
            'Edition unavailable. Saved cases are ready to play.',
          ),
        );
    } finally {
      refreshing = false;
    }
  }

  Future<void> editTopics() async {
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TopicSheet(interests),
    );
    if (result == null || !mounted) return;
    try {
      await store.setInterests(result);
      if (mounted) setState(() => interests = result);
    } catch (_) {
      notice(
        tr('No se pudieron guardar tus temas.', 'Could not save your topics.'),
      );
    }
  }

  Future<void> openRound(CaseRound first, {bool offTopic = false}) async {
    CaseRound? nextAfter(CaseRound current) => selectRounds(
      edition!.rounds,
      interests,
      saved,
      offTopic: offTopic,
    ).where((r) => r.threadUrl != current.threadUrl).firstOrNull;

    var round = saved[first.id]?.round ?? first;
    while (mounted) {
      final current = round;
      final hasNext = nextAfter(current) != null;
      final advance = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => RoundPlayer(
            round: current,
            initial: saved[current.id]?.progress ?? const RoundProgress(),
            hasNext: hasNext,
            finishInBackground: (pending, received) async {
              final updated = await store.finishPending(
                current.id,
                pending,
                received,
              );
              if (updated &&
                  mounted &&
                  identical(saved[current.id]?.progress, pending)) {
                setState(
                  () => saved[current.id] = SavedRound(current, received),
                );
              }
              // A newer defense or a deletion also settles this old request.
              return true;
            },
            onSave: (p) async {
              await store.save(current, p);
              if (mounted)
                setState(
                  () => saved = {
                    current.id: SavedRound(current, p),
                    ...(Map.of(saved)..remove(current.id)),
                  },
                );
            },
          ),
        ),
      );
      if (advance != true || !mounted) return;
      final next = nextAfter(current);
      if (next == null) return;
      round = saved[next.id]?.round ?? next;
    }
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final loaded = edition;
    return Scaffold(
      backgroundColor: _paper,
      bottomNavigationBar: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: _rule)),
          ),
          child: Row(
            children: [
              for (final (i, label, icon) in [
                (0, tr('Para ti', 'For you'), Icons.view_agenda_outlined),
                (1, 'Offtopic', Icons.explore_outlined),
                (2, tr('Cuaderno', 'Notebook'), Icons.menu_book_outlined),
              ])
                Expanded(
                  child: Semantics(
                    selected: tab == i,
                    button: true,
                    child: InkWell(
                      onTap: () => setState(() => tab = i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              icon,
                              size: 22,
                              color: tab == i ? _ink : Colors.black54,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              label,
                              style: TextStyle(
                                fontWeight: tab == i
                                    ? FontWeight.w800
                                    : FontWeight.normal,
                                fontSize: 12,
                              ),
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              margin: const EdgeInsets.only(top: 3),
                              height: 3,
                              width: tab == i ? 22 : 0,
                              color: _orange,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(19, 5, 12, 4),
              child: Row(
                children: [
                  Image.asset('assets/logo.png', width: 31, height: 31),
                  const SizedBox(width: 8),
                  const Text(
                    'CaseGen',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 24,
                      letterSpacing: -1.4,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: tr('Configuración', 'Settings'),
                    onPressed: () => openAiSettings(context),
                    icon: const Icon(Icons.tune, size: 22),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: _rule),
            Expanded(
              child: loaded == null
                  ? Center(
                      child: failed
                          ? TextButton(
                              onPressed: load,
                              child: Text(tr('Reintentar', 'Retry')),
                            )
                          : const CircularProgressIndicator(),
                    )
                  : tab == 2
                  ? _notebook()
                  : _feed(loaded),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feed(RoundEdition loaded) {
    final off = tab == 1;
    final deck = selectRounds(loaded.rounds, interests, saved, offTopic: off);
    final hero = deck.firstOrNull;
    final rest = deck.skip(1).toList();
    final caughtUp =
        deck.isEmpty &&
        selectRounds(
          loaded.rounds,
          interests,
          const {},
          offTopic: off,
        ).isNotEmpty;
    return RefreshIndicator(
      onRefresh: () => refresh(manual: true),
      child: ListView(
        key: PageStorageKey('forum-$off'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 15,
            children: [
              Text(
                off ? 'Offtopic' : tr('Para ti', 'For you'),
                style: _headline,
              ),
              TextButton.icon(
                onPressed: editTopics,
                icon: const Icon(Icons.tune, size: 15),
                label: Text(
                  interests.isEmpty
                      ? tr('Elegir mis temas', 'Choose my topics')
                      : tr(
                          'Mis temas (${interests.length})',
                          'My topics (${interests.length})',
                        ),
                ),
              ),
            ],
          ),
          if (off)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                interests.isEmpty
                    ? tr(
                        'Una vuelta por ciencia, sociedad y cultura.',
                        'A detour through science, society and culture.',
                      )
                    : tr(
                        'Historias fuera de tus temas habituales.',
                        'Stories outside your usual topics.',
                      ),
                style: _meta,
              ),
            ),
          if (hero != null) ...[
            const SizedBox(height: 8),
            Material(
              color: _ink,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
              child: InkWell(
                onTap: () => openRound(hero, offTopic: off),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: Image.asset(
                        off
                            ? 'assets/offtopic-cover.webp'
                            : 'assets/forum-cover.webp',
                        height: 124,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, .1),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${hero.company}  ·  ${MaterialLocalizations.of(context).formatCompactDate(DateTime.parse(hero.date))}',
                            style: _meta.copyWith(
                              color: const Color(0xffdbcdbd),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            hero.copy.title,
                            style: _headline.copyWith(
                              fontSize: 32,
                              color: _paper,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            hero.copy.hook,
                            style: const TextStyle(
                              color: _paper,
                              fontSize: 15,
                              height: 1.34,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tr(
                              'Del hilo de HN · @${hero.voices.first.author} y @${hero.voices.last.author}',
                              'From HN · @${hero.voices.first.author} and @${hero.voices.last.author}',
                            ),
                            style: _meta.copyWith(
                              fontSize: 12,
                              color: const Color(0xffdbcdbd),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _action(hero),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.arrow_forward,
                                color: Color(0xffff7950),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 15),
              child: Text(
                caughtUp
                    ? tr(
                        'Has terminado los debates de esta selección. Tus defensas están en el Cuaderno.',
                        'You’ve finished this selection. Your defenses are in the Notebook.',
                      )
                    : tr(
                        'La edición aún no tiene un debate con este filtro.',
                        'The edition has no debate matching this filter yet.',
                      ),
              ),
            ),
          if (rest.isNotEmpty) ...[
            const SizedBox(height: 23),
            Text(
              tr('Más para debatir', 'More to debate'),
              style: _headline.copyWith(fontSize: 25),
            ),
            for (final r in rest.take(
              expandedTabs.contains(off) ? rest.length : 2,
            ))
              _row(r, () => openRound(r, offTopic: off)),
            if (rest.length > 2)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    if (!expandedTabs.remove(off)) expandedTabs.add(off);
                  }),
                  icon: Icon(
                    expandedTabs.contains(off)
                        ? Icons.expand_less
                        : Icons.expand_more,
                  ),
                  label: Text(
                    expandedTabs.contains(off)
                        ? tr('Ver menos', 'Show fewer')
                        : tr(
                            'Ver los otros ${rest.length - 2}',
                            'Show ${rest.length - 2} more',
                          ),
                  ),
                ),
              ),
          ],
          const Divider(height: 34, color: _rule),
          RadarScreen(
            key: ValueKey('${off}_${(interests.toList()..sort()).join(',')}'),
            interests: interests,
            offTopic: off,
            saved: saved,
            onPlay: (r) => openRound(r, offTopic: off),
          ),
        ],
      ),
    );
  }

  String _action(CaseRound r) {
    final p = saved[r.id]?.progress;
    return p == null
        ? tr('Tomar postura', 'Take a stand')
        : tr('Continuar mi defensa', 'Continue my defense');
  }

  Widget _row(CaseRound r, VoidCallback onTap) => ListTile(
    contentPadding: EdgeInsets.zero,
    onTap: onTap,
    title: Text(
      r.copy.title,
      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
    ),
    subtitle: Text('${r.company}  ·  ${r.copy.topic}'),
    trailing: const Icon(Icons.north_east, size: 17),
  );
  Future<void> deleteDefense(SavedRound entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('¿Borrar esta defensa?', 'Delete this defense?')),
        content: Text(entry.round.copy.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Borrar', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await store.delete(entry.round.id);
      if (mounted) setState(() => saved.remove(entry.round.id));
    } catch (_) {
      notice(
        tr('No se pudo borrar la defensa.', 'Could not delete the defense.'),
      );
    }
  }

  Widget _notebook() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
    children: [
      Text(tr('Mi cuaderno', 'My notebook'), style: _headline),
      const SizedBox(height: 10),
      Text(
        tr(
          'Tus posturas, las objeciones que elegiste y cómo respondiste.',
          'Your positions, the objections you picked and how you answered.',
        ),
        style: _meta,
      ),
      const SizedBox(height: 18),
      if (storageIssue)
        TextButton(
          onPressed: load,
          child: Text(tr('Volver a cargar el cuaderno', 'Reload notebook')),
        ),
      if (saved.isEmpty)
        OutlinedButton.icon(
          onPressed: () => setState(() => tab = 0),
          icon: const Icon(Icons.edit_outlined),
          label: Text(
            tr('Escribir mi primera defensa', 'Write my first defense'),
          ),
        ),
      for (final s in saved.values)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            s.round.copy.title,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(_notebookStatus(s.progress)),
          trailing: IconButton(
            tooltip: tr('Borrar defensa', 'Delete defense'),
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () => deleteDefense(s),
          ),
          onTap: () => openRound(s.round),
        ),
      const Divider(height: 32, color: _rule),
      ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: editTopics,
        leading: const Icon(Icons.tune),
        title: Text(tr('Mis temas', 'My topics')),
        subtitle: Text(
          interests.isEmpty
              ? tr('Elegir intereses', 'Choose interests')
              : interests.map(interestLabel).join(' · '),
        ),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.inventory_2_outlined),
        title: Text(tr('Archivo de casos', 'Case archive')),
        subtitle: Text(
          tr(
            'Negocios, Campo FDE y tus propuestas anteriores.',
            'Business cases, FDE fieldwork and your earlier proposals.',
          ),
        ),
        trailing: const Icon(Icons.arrow_forward),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const Library()),
        ),
      ),
    ],
  );

  String _notebookStatus(RoundProgress progress) {
    if (progress.debateDraft.isNotEmpty) {
      return tr('Debate con IA · Borrador', 'AI debate · Draft');
    }
    if (progress.debatePending) {
      return tr('Debate con IA · Pendiente', 'AI debate · Pending');
    }
    if (progress.debateTurns.isNotEmpty) {
      return tr('Defensa y debate con IA', 'Defense and AI debate');
    }
    return progress.complete
        ? tr('Defensa y réplica', 'Defense and reply')
        : tr('En curso', 'In progress');
  }
}

class TopicSheet extends StatefulWidget {
  final Set<String> initial;
  const TopicSheet(this.initial, {super.key});
  @override
  State<TopicSheet> createState() => _TopicSheetState();
}

class _TopicSheetState extends State<TopicSheet> {
  late final topics = {...widget.initial};
  final word = TextEditingController();
  @override
  void dispose() {
    word.dispose();
    super.dispose();
  }

  void addWord() {
    final t = word.text.trim().toLowerCase();
    if (t.isEmpty) return;
    setState(() => topics.add('@$t'));
    word.clear();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Mis temas', 'My topics'), style: _headline),
            const SizedBox(height: 8),
            Text(
              tr(
                'Elige qué quieres encontrar en Para ti. Offtopic buscará fuera de esa selección.',
                'Choose what belongs in For you. Offtopic looks beyond these choices.',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final id in topicNames.keys)
                  FilterChip(
                    label: Text(topicName(id)),
                    selected: topics.contains(id),
                    onSelected: (yes) => setState(
                      () => yes ? topics.add(id) : topics.remove(id),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: word,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => addWord(),
              decoration: InputDecoration(
                labelText: tr('Seguir una palabra', 'Follow a keyword'),
                hintText: 'Flutter, Nintendo…',
                suffixIcon: IconButton(
                  tooltip: tr('Añadir', 'Add'),
                  icon: const Icon(Icons.add),
                  onPressed: addWord,
                ),
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final t in topics.where((t) => t.startsWith('@')))
                  InputChip(
                    label: Text(interestLabel(t)),
                    onDeleted: () => setState(() => topics.remove(t)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                addWord();
                Navigator.pop(context, topics);
              },
              child: Text(tr('Guardar mis temas', 'Save my topics')),
            ),
          ],
        ),
      ),
    ),
  );
}
