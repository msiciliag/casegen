import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'cover.dart';
import 'game_style.dart';
import 'language.dart';
import 'radar_data.dart';
import 'rounds.dart';

class RadarScreen extends StatefulWidget {
  final Set<String> interests;
  final bool offTopic;

  /// Saved defenses keyed by round ID. Editorial and live rounds can share a thread.
  final Map<String, SavedRound> saved;
  final Future<void> Function(CaseRound round) onPlay;
  final RadarApi api;
  final RadarCache cache;
  const RadarScreen({
    super.key,
    required this.interests,
    required this.offTopic,
    required this.onPlay,
    this.saved = const {},
    this.api = const RadarApi(),
    this.cache = const RadarCache(),
  });
  @override
  State<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends State<RadarScreen> {
  RadarEdition? edition;
  bool loading = false, failed = false;
  int limit = 4;

  String? activeTerm;
  int searchRequest = 0;
  RadarEdition? matches;
  bool searching = false, searchFailed = false, partial = false;

  Future<void> search(String term) async {
    final ticket = ++searchRequest;
    final key = 'query:$term';
    setState(() {
      if (activeTerm != term) matches = null;
      activeTerm = term;
      searching = true;
      searchFailed = false;
      partial = false;
      limit = 4;
    });
    try {
      final cached = await widget.cache.read(key: key);
      if (mounted && searchRequest == ticket && cached != null)
        setState(() => matches = cached);
    } catch (_) {
      /* A missing cache does not block a search. */
    }
    if (!mounted || searchRequest != ticket) return;
    try {
      final result = await widget.api.search(term);
      if (!mounted || searchRequest != ticket) return;
      setState(() {
        partial = result.partial;
        matches = result.edition;
      });
      if (!result.partial) {
        try {
          await widget.cache.save(result.edition, key: key);
        } catch (_) {
          /* The retrieved results stay visible. */
        }
      }
    } catch (_) {
      if (mounted && searchRequest == ticket)
        setState(() => searchFailed = true);
    } finally {
      if (mounted && searchRequest == ticket) setState(() => searching = false);
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading) return;
    setState(() {
      loading = true;
      failed = false;
    });
    if (edition == null) {
      try {
        final cached = await widget.cache.read();
        if (mounted && cached != null) setState(() => edition = cached);
      } catch (_) {
        /* A missing cache still permits a network refresh. */
      }
    }
    if (!mounted) return;
    try {
      final fresh = await widget.api.fetch();
      if (!mounted) return;
      setState(() => edition = fresh);
      try {
        await widget.cache.save(fresh);
      } catch (_) {
        /* Live stories remain readable when storage is unavailable. */
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(RadarStory story) async {
    final round = await showModalBottomSheet<CaseRound>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .85,
        child: _StorySheet(story: story, api: widget.api),
      ),
    );
    if (round != null && mounted) await widget.onPlay(round);
  }

  @override
  Widget build(BuildContext context) {
    final terms =
        widget.offTopic
              ? <String>[]
              : [
                  for (final tag in widget.interests)
                    if (tag.startsWith('@') && tag.length > 1) tag.substring(1),
                ]
          ..sort();
    final term = terms.contains(activeTerm) ? activeTerm : null;
    final searchingView = term != null;
    final current = searchingView ? matches : edition;
    final all = current?.stories ?? const <RadarStory>[];
    final selected = searchingView
        ? all.where((story) => story.matchesTerm(term)).toList()
        : radarSelection(
            all,
            widget.interests,
            offTopic: widget.offTopic,
          ).toList();
    final savedByThread = <int, SavedRound>{};
    for (final saved in widget.saved.values) {
      final id = int.tryParse(
        Uri.parse(saved.round.threadUrl).queryParameters['id'] ?? '',
      );
      if (id == null) continue;
      final earlier = savedByThread[id];
      if (earlier == null ||
          (earlier.progress.complete && !saved.progress.complete)) {
        savedByThread[id] = saved;
      }
    }
    final selectedIds = selected.map((story) => story.id).toSet();
    final liveIds = all.map((story) => story.id).toSet();
    final drafts = savedByThread.entries
        .where((entry) {
          if (entry.value.progress.complete) return false;
          if (selectedIds.contains(entry.key)) return true;
          // A draft's snapshot survives the story falling out of the HN feed.
          final round = entry.value.round;
          if (searchingView ||
              liveIds.contains(entry.key) ||
              round.id != 'hn-${entry.key}')
            return false;
          if (widget.interests.isEmpty) return !widget.offTopic;
          final original = round.es.setup == round.en.setup
              ? round.es.setup
              : '';
          final text = '${round.en.title} ${round.company} $original';
          final match = widget.interests.any(
            (key) => key.startsWith('@')
                ? matchesKeyword(text, key.substring(1))
                : round.tags.contains(key),
          );
          return match != widget.offTopic;
        })
        .map((entry) => entry.value);
    final visible = selected
        .where((story) => !savedByThread.containsKey(story.id))
        .toList();
    final showBusy = searchingView ? searching : loading;
    final showError = searchingView ? searchFailed : failed;
    final when = current?.fetched.toLocal();
    final locale = MaterialLocalizations.of(context);
    final stamp = when == null
        ? ''
        : '${locale.formatShortDate(when)} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(when))}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Hacker News',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              onPressed: showBusy
                  ? null
                  : searchingView
                  ? () => search(term)
                  : load,
              tooltip: tr('Actualizar historias', 'Refresh stories'),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        if (terms.isNotEmpty) ...[
          Text(
            tr(
              'Estas búsquedas envían la palabra elegida a HN Search (Algolia).',
              'These searches send the selected keyword to HN Search (Algolia).',
            ),
            style: meta.copyWith(color: muted),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final word in terms)
                ActionChip(
                  label: Text(
                    tr(
                      'Buscar «$word» en Hacker News',
                      'Search Hacker News for “$word”',
                    ),
                  ),
                  avatar: const Icon(Icons.search, size: 16),
                  onPressed: searching ? null : () => search(word),
                ),
            ],
          ),
        ],
        if (searchingView)
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Resultados de «$term»', 'Results for “$term”'),
                  style: meta,
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  searchRequest++;
                  activeTerm = null;
                  searching = false;
                  matches = null;
                  limit = 4;
                }),
                child: Text(tr('Volver a la lista', 'Back to stories')),
              ),
            ],
          ),
        if (when != null)
          Text(
            tr('Consultado el $stamp', 'Checked $stamp'),
            style: meta.copyWith(color: muted),
          ),
        if (showBusy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2, color: orange),
        ],
        if (showError)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    when == null
                        ? tr(
                            'Hacker News no responde.',
                            'Hacker News is unavailable.',
                          )
                        : tr(
                            'Sin actualizar. Estás viendo la última lista guardada.',
                            'Couldn’t refresh. Showing the saved stories.',
                          ),
                  ),
                ),
                TextButton(
                  onPressed: searchingView ? () => search(term) : load,
                  child: Text(tr('Reintentar', 'Retry')),
                ),
              ],
            ),
          ),
        if (searchingView && partial)
          Text(
            tr(
              'Algunas historias no han cargado.',
              'Some stories could not be loaded.',
            ),
            style: meta.copyWith(color: muted),
          ),
        for (final saved in drafts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_note_rounded),
            title: Text(saved.round.copy.title),
            subtitle: Text(tr('Retomar mi defensa', 'Resume my defense')),
            trailing: const Icon(Icons.arrow_forward_rounded, size: 19),
            onTap: () => widget.onPlay(saved.round),
          ),
        if (selected.isNotEmpty && visible.isEmpty && drafts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              tr(
                'Tus defensas de estas historias están en el Cuaderno.',
                'Your defenses of these stories are in the Notebook.',
              ),
            ),
          ),
        if (current != null && selected.isEmpty && drafts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              tr(
                searchingView
                    ? 'No hay resultados con debate para esta búsqueda.'
                    : 'Sin coincidencias en las historias actuales.',
                searchingView
                    ? 'No results with discussion for this search.'
                    : 'No matches in the current stories.',
              ),
            ),
          ),
        for (final story in visible.take(limit)) ...[
          const Divider(height: 1),
          InkWell(
            onTap: () => open(story),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(story.domain, style: meta.copyWith(color: muted)),
                  const SizedBox(height: 3),
                  Text(
                    story.title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.24,
                    ),
                  ),
                  if (story.points != null || story.comments != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (story.points case final count?)
                          count == 1
                              ? tr('1 punto', '1 point')
                              : tr('$count puntos', '$count points'),
                        if (story.comments case final count?)
                          count == 1
                              ? tr('1 comentario', '1 comment')
                              : tr('$count comentarios', '$count comments'),
                      ].join(' · '),
                      style: meta.copyWith(color: muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (visible.length > limit)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => limit += 4),
              child: Text(tr('Ver más historias', 'More stories')),
            ),
          ),
      ],
    );
  }
}

class _StorySheet extends StatefulWidget {
  final RadarStory story;
  final RadarApi api;
  const _StorySheet({required this.story, required this.api});
  @override
  State<_StorySheet> createState() => _StorySheetState();
}

class _StorySheetState extends State<_StorySheet> {
  late Future<List<RadarComment>> replies = widget.api.comments(widget.story);

  Future<void> openLink(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.inAppBrowserView)) return;
    } catch (_) {
      /* The host may not have a browser available. */
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('No se pudo abrir el enlace.', 'Could not open the link.'),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final story = widget.story;
    final hasArticle = story.article != null && story.article != story.thread;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 32),
      children: [
        Text(story.domain, style: meta.copyWith(color: muted)),
        const SizedBox(height: 8),
        Text(story.title, style: heading.copyWith(fontSize: 26)),
        if (story.text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SelectableText(story.text, style: body),
          ),
        const SizedBox(height: 14),
        if (hasArticle)
          FilledButton.icon(
            onPressed: () => openLink(story.article!),
            icon: const Icon(Icons.open_in_new, size: 17),
            label: Text(tr('Leer el artículo', 'Read the article')),
          ),
        OutlinedButton.icon(
          onPressed: () => openLink(story.thread),
          icon: const Icon(Icons.forum_outlined, size: 17),
          label: Text(
            tr('Abrir el hilo en Hacker News', 'Open the Hacker News thread'),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          tr('En el hilo', 'In the thread'),
          style: heading.copyWith(fontSize: 21),
        ),
        const SizedBox(height: 6),
        FutureBuilder<List<RadarComment>>(
          future: replies,
          builder: (ctx, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const LinearProgressIndicator(minHeight: 2);
            if (snapshot.hasError)
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      'No se pudieron cargar los comentarios.',
                      'Comments could not be loaded.',
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => replies = widget.api.comments(story)),
                    child: Text(tr('Reintentar', 'Retry')),
                  ),
                ],
              );
            final comments = snapshot.data ?? const [];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (comments.length == 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, radarRound(story, comments)),
                      child: Text(
                        tr('Defender mi decisión', 'Defend my decision'),
                      ),
                    ),
                  ),
                if (comments.isNotEmpty)
                  Text(
                    tr(
                      'Fragmentos en su idioma original.',
                      'Excerpts in their original language.',
                    ),
                    style: meta.copyWith(color: muted),
                  ),
                for (final comment in comments) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => openLink(comment.link),
                      icon: const Icon(Icons.open_in_new, size: 15),
                      label: Text('@${comment.by}'),
                    ),
                  ),
                  SelectableText(comment.text, style: body),
                ],
                if (comments.length < 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      tr(
                        'Para jugar hacen falta dos intervenciones de personas distintas.',
                        'Playing requires replies from two different people.',
                      ),
                      style: meta.copyWith(color: muted),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
