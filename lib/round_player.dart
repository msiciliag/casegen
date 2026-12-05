import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai.dart' show Connection, ReviewError, openAiSettings;
import 'debate_ai.dart';
import 'language.dart';
import 'rounds.dart';

part 'round_debate_panel.dart';

const _paper = Color(0xFFF5F2EA);
const _ink = Color(0xFF191915);
const _orange = Color(0xFFFF520D);
const _muted = Color(0xFF55564D);
const _rule = Color(0xFFC9C6B9);
const _reading = TextStyle(fontSize: 16, height: 1.4, color: _ink);
const _label = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w700,
  color: _muted,
);
const _headline = TextStyle(
  fontFamily: 'Newsreader',
  fontSize: 31,
  height: 1.07,
  letterSpacing: -.8,
  fontWeight: FontWeight.w700,
  color: _ink,
);

class RoundPlayer extends StatefulWidget {
  final CaseRound round;
  final RoundProgress initial;
  final Future<void> Function(RoundProgress) onSave;
  final Future<bool> Function(RoundProgress pending, RoundProgress received)?
  finishInBackground;
  final bool hasNext;
  final Future<String> Function(Connection, CaseRound, RoundProgress)
  requestReply;
  final Future<Connection?> Function() readConnection;
  const RoundPlayer({
    super.key,
    required this.round,
    required this.initial,
    required this.onSave,
    this.finishInBackground,
    required this.hasNext,
    this.requestReply = requestDebateReply,
    this.readConnection = Connection.read,
  });

  @override
  State<RoundPlayer> createState() => _RoundPlayerState();
}

enum _ExitChoice { edit, retry, discard }

class _RoundPlayerState extends State<RoundPlayer> {
  late RoundProgress progress = widget.initial;
  late final argument = TextEditingController(text: progress.argument);
  late final reply = TextEditingController(text: progress.reply);
  late final debate = TextEditingController(text: progress.debateDraft);
  final scroll = ScrollController();
  Future<void> writes = Future.value();
  int revision = 0;
  bool busy = false, dirty = false, failed = false;
  Connection? connection;
  bool loadingConnection = false, answering = false, departed = false;
  String? debateError;
  String? unsavedResponseKey;

  // Retain a dispatched request if its reader is closed before the answer is
  // saved. A second reader can await the same response without calling again.
  static final _requests = <String, Future<String>>{};
  String requestKey(RoundProgress p) => jsonEncode([
    widget.round.id,
    p.pick,
    p.replyTo,
    p.argument,
    p.reply,
    for (final t in p.debateTurns) t.toJson(),
  ]);

  @override
  void initState() {
    super.initState();
    if (progress.complete) {
      loadConnection();
      if (progress.debatePending) {
        final key = requestKey(progress);
        final flight = _requests[key];
        if (flight != null) {
          answering = true;
          receiveReply(key, flight);
        }
      }
    }
  }

  @override
  void dispose() {
    argument.dispose();
    reply.dispose();
    debate.dispose();
    scroll.dispose();
    super.dispose();
  }

  RoundProgress snapshot({
    int? pick,
    int? clues,
    int? replyTo,
    bool? locked,
    bool? complete,
    List<DebateTurn>? debateTurns,
    String? debateDraft,
    bool? debatePending,
  }) => RoundProgress(
    clues: clues ?? progress.clues,
    pick: pick ?? progress.pick,
    argument: argument.text,
    locked: locked ?? progress.locked,
    replyTo: replyTo ?? progress.replyTo,
    reply: reply.text,
    complete: complete ?? progress.complete,
    debateTurns: debateTurns ?? progress.debateTurns,
    debateDraft: debateDraft ?? debate.text,
    debatePending: debatePending ?? progress.debatePending,
  );

  // A slow draft write cannot overwrite a more recent argument or a closed round.
  Future<void> persist(RoundProgress next) {
    final serial = ++revision;
    final store = widget.onSave;
    final responseKey = unsavedResponseKey;
    final write = writes.then((_) async {
      if (serial != revision) return;
      await store(next);
      if (responseKey != null && responseKey == unsavedResponseKey) {
        _requests.remove(responseKey);
        unsavedResponseKey = null;
      }
    });
    writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> edit(RoundProgress next) async {
    if (busy || answering) return;
    setState(() {
      progress = next;
      dirty = true;
      failed = false;
    });
    try {
      await persist(next);
      if (mounted && !busy && identical(next, progress))
        setState(() => dirty = false);
    } catch (_) {
      if (mounted && !busy && identical(next, progress))
        setState(() => failed = true);
    }
  }

  void leaveRoute(bool next) {
    departed = true;
    Navigator.pop(context, next);
  }

  Future<void> leave({bool next = false}) async {
    if (busy) return;
    if (!dirty) {
      leaveRoute(next);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    while (mounted) {
      if (failed) {
        final choice = await showDialog<_ExitChoice>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(
              tr('Hay cambios sin guardar', 'You have unsaved changes'),
            ),
            content: Text(
              tr(
                'Si sales ahora, perderás los últimos cambios de esta partida.',
                'Leaving now will discard your latest changes to this round.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, _ExitChoice.edit),
                child: Text(tr('Seguir editando', 'Keep editing')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, _ExitChoice.discard),
                child: Text(tr('Salir sin guardar', 'Leave without saving')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, _ExitChoice.retry),
                child: Text(tr('Reintentar', 'Retry')),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (choice == _ExitChoice.discard) {
          _requests.remove(unsavedResponseKey);
          leaveRoute(next);
          return;
        }
        if (choice != _ExitChoice.retry) {
          setState(() => busy = false);
          return;
        }
      }
      try {
        await persist(progress);
      } catch (_) {
        if (mounted) setState(() => failed = true);
        continue;
      }
      if (mounted) leaveRoute(next);
      return;
    }
  }

  Future<void> advance() async {
    if (busy) return;
    if (progress.complete) {
      await leave(next: widget.hasNext);
      return;
    }
    final next = snapshot(locked: true, complete: progress.locked);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      await persist(next);
    } catch (_) {
      if (mounted)
        setState(() {
          busy = false;
          dirty = true;
          failed = true;
        });
      return;
    }
    if (!mounted) return;
    setState(() {
      progress = next;
      dirty = false;
      failed = false;
      busy = false;
    });
    HapticFeedback.lightImpact();
    scroll.jumpTo(0);
    if (next.complete) loadConnection();
  }

  Future<void> loadConnection() async {
    setState(() => loadingConnection = true);
    Connection? loaded;
    try {
      loaded = await widget.readConnection();
    } catch (_) {
      // The settings screen can repair an unavailable secure-storage entry.
    }
    if (mounted && !departed)
      setState(() {
        connection = loaded;
        loadingConnection = false;
      });
  }

  Future<void> configureDebate() async {
    await openAiSettings(context);
    if (mounted) await loadConnection();
  }

  bool get canWriteDebate =>
      progress.debateTurns.lastOrNull?.role == 'assistant';

  Future<void> saveLocalReply() async {
    if (busy || answering || !canWriteDebate || debate.text.trim().isEmpty)
      return;
    final next = snapshot(
      debateTurns: [
        ...progress.debateTurns,
        DebateTurn('user', debate.text.trim()),
      ],
      debateDraft: '',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      await persist(next);
      if (!mounted) return;
      debate.clear();
      setState(() {
        progress = next;
        dirty = false;
        failed = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          failed = true;
          dirty = true;
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> askDebate() async {
    final config = connection;
    if (config == null ||
        busy ||
        answering ||
        failed ||
        progress.debateTurns.where((t) => t.role == 'assistant').length >= 3 ||
        (canWriteDebate && debate.text.trim().isEmpty))
      return;
    final sent = snapshot(
      debateTurns: [
        ...progress.debateTurns,
        if (canWriteDebate) DebateTurn('user', debate.text.trim()),
      ],
      debateDraft: '',
      debatePending: true,
    );
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      debateError = null;
    });
    try {
      await persist(sent);
    } catch (_) {
      if (mounted)
        setState(() {
          busy = false;
          dirty = true;
          failed = true;
        });
      return;
    }
    if (!mounted) return;
    debate.clear();
    setState(() {
      progress = sent;
      busy = false;
      dirty = false;
      answering = true;
    });
    final key = requestKey(sent);
    final flight = _requests.putIfAbsent(
      key,
      () => Future.sync(() => widget.requestReply(config, widget.round, sent)),
    );
    await receiveReply(key, flight);
  }

  Future<void> receiveReply(String key, Future<String> flight) async {
    final pending = progress;
    final finish = widget.finishInBackground;
    late final String answer;
    try {
      answer = (await flight).trim();
      if (answer.isEmpty) throw const FormatException('Empty reply');
    } catch (e) {
      if (_requests[key] == flight) _requests.remove(key);
      if (mounted && !departed)
        setState(() {
          answering = false;
          debateError = e is ReviewError
              ? e.message
              : tr('No se recibió una respuesta.', 'No response was received.');
        });
      return;
    }
    final received = RoundProgress(
      pick: pending.pick,
      clues: pending.clues,
      argument: pending.argument,
      replyTo: pending.replyTo,
      reply: pending.reply,
      locked: pending.locked,
      complete: pending.complete,
      debateTurns: [...pending.debateTurns, DebateTurn('assistant', answer)],
    );
    if (!mounted || departed) {
      if (finish != null) {
        try {
          if (await finish(pending, received) && _requests[key] == flight)
            _requests.remove(key);
        } catch (_) {
          // Keep the received response available for a local save on reopen.
        }
      }
      return;
    }
    unsavedResponseKey = key;
    setState(() {
      progress = received;
      dirty = true;
      busy = true;
      answering = false;
    });
    try {
      await persist(received);
      if (mounted)
        setState(() {
          dirty = false;
          failed = false;
        });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openLink(String url) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication))
        return;
    } catch (_) {
      // The platform may lack a browser.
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

  Future<void> copyDefense(String position) async {
    final round = widget.round;
    final author = round.voices[progress.replyTo!].author;
    final replyHeading = tr('Mi réplica a @$author', 'My reply to @$author');
    final text = [
      round.copy.title,
      position,
      progress.argument,
      '$replyHeading\n${progress.reply}',
      if (progress.debateTurns.isNotEmpty) ...[
        tr('Simulación con IA', 'AI simulation'),
        for (final t in progress.debateTurns)
          '${t.role == "assistant" ? tr("Contraargumento de la IA", "AI counterargument") : tr("Mi respuesta", "My response")}\n${t.text}',
      ],
      round.threadUrl,
    ].join('\n\n');
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      message = tr('Defensa copiada.', 'Defense copied.');
    } catch (_) {
      message = tr(
        'No se pudo copiar la defensa.',
        'Could not copy the defense.',
      );
    }
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final round = widget.round;
    final copy = round.copy;
    final live = round.id.startsWith('hn-');
    final p = progress;
    final stages = [
      tr('Defensa', 'Defense'),
      tr('Réplica', 'Reply'),
      tr('Cierre', 'Recap'),
    ];
    final stage = p.complete
        ? 2
        : p.locked
        ? 1
        : 0;
    final own = tr('Mi propia postura', 'My own position');
    final positions = [...copy.options, own];
    final ready =
        p.complete ||
        (p.locked
            ? p.replyTo != null && reply.text.trim().isNotEmpty
            : p.pick != null && argument.text.trim().isNotEmpty);
    final hasAnswerDraft =
        p.complete && canWriteDebate && debate.text.trim().isNotEmpty;
    final canContinueDebate =
        hasAnswerDraft &&
        connection != null &&
        !loadingConnection &&
        p.debateTurns.where((t) => t.role == 'assistant').length < 3;
    String action;
    IconData actionIcon;
    Future<void> Function() perform;
    if (p.complete && failed) {
      action = tr('Reintentar solo el guardado', 'Retry saving locally');
      actionIcon = Icons.save_outlined;
      perform = () => edit(progress);
    } else if (hasAnswerDraft) {
      action = canContinueDebate
          ? tr('Responder y pedir otro turno', 'Reply and request another turn')
          : tr('Guardar mi respuesta', 'Save my response');
      actionIcon = canContinueDebate ? Icons.forum_outlined : Icons.check;
      perform = canContinueDebate ? askDebate : saveLocalReply;
    } else {
      action = p.complete
          ? widget.hasNext
                ? tr('Siguiente reto', 'Next challenge')
                : tr('Volver', 'Go back')
          : p.locked
          ? tr('Guardar mi réplica', 'Save my reply')
          : tr('Contrastar mi defensa', 'Compare my defense');
      actionIcon = p.locked && !p.complete ? Icons.check : Icons.arrow_forward;
      perform = advance;
    }
    final offerLocalSave = canContinueDebate && !failed;

    return PopScope(
      canPop: !dirty && !busy && !answering,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          departed = true;
        } else if (!busy) {
          leave();
        }
      },
      child: Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          titleSpacing: 0,
          backgroundColor: _paper,
          surfaceTintColor: Colors.transparent,
          foregroundColor: _ink,
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            icon: const BackButtonIcon(),
            onPressed: busy ? null : leave,
          ),
          title: Text(
            round.company,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              letterSpacing: -.4,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 18),
              child: Row(
                children: [
                  for (int i = 0; i < stages.length; i++)
                    Container(
                      width: 14,
                      height: 5,
                      margin: const EdgeInsetsDirectional.only(end: 3),
                      color: i <= stage ? _ink : _rule,
                    ),
                  const SizedBox(width: 6),
                  Text(stages[stage], style: _label.copyWith(color: _ink)),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: Container(
          margin: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          decoration: const BoxDecoration(
            color: _paper,
            border: Border(top: BorderSide(color: _rule)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (failed)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          tr(
                            'No se pudo guardar. Vuelve a intentarlo.',
                            'Could not save your game. Please try again.',
                          ),
                          style: _label,
                        ),
                      ),
                    if (offerLocalSave)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            tr(
                              'IA · ${connection!.url.authority}',
                              'AI · ${connection!.url.authority}',
                            ),
                            style: _label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            onPressed: ready && !busy ? perform : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: _orange,
                              foregroundColor: _ink,
                              disabledBackgroundColor: const Color(0xFFE0DDD3),
                              disabledForegroundColor: _muted,
                              minimumSize: const Size(48, 48),
                              padding: EdgeInsets.symmetric(
                                horizontal: offerLocalSave ? 12 : 20,
                                vertical: 15,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    action,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(actionIcon, size: 20),
                              ],
                            ),
                          ),
                        ),
                        if (offerLocalSave) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: busy || answering
                                  ? null
                                  : saveLocalReply,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _ink,
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(9),
                                ),
                              ),
                              child: Text(
                                tr('Solo guardar', 'Just save'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  Text(copy.topic, style: _label),
                  const SizedBox(height: 6),
                  Semantics(
                    header: true,
                    child: Text(copy.title, style: _headline),
                  ),
                  const SizedBox(height: 16),
                  if (!p.locked) ...[
                    Text(copy.setup, style: _reading),
                    _link(
                      tr(
                        'Leer el artículo original',
                        'Read the original article',
                      ),
                      round.sourceUrl,
                    ),
                    if (live)
                      ExpansionTile(
                        key: PageStorageKey('preview-${round.id}'),
                        tilePadding: EdgeInsets.zero,
                        title: Text(
                          tr(
                            'Consultar las dos intervenciones',
                            'Read both comments',
                          ),
                          style: _label.copyWith(color: _ink),
                        ),
                        children: [
                          for (final voice in round.voices)
                            _VoiceCard(
                              author: voice.author,
                              body: voice.text,
                              live: true,
                              selected: false,
                              choose: null,
                              readOriginal: () => openLink(voice.url),
                            ),
                        ],
                      ),
                    for (int i = 0; i < p.clues; i++)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Semantics(
                          liveRegion: i == p.clues - 1,
                          child: Text(
                            copy.clues[i],
                            style: _reading.copyWith(color: _muted),
                          ),
                        ),
                      ),
                    if (p.clues < copy.clues.length)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          style: _textButton(),
                          icon: const Icon(Icons.add, size: 16),
                          label: Text(
                            tr('Leer más contexto', 'Read more context'),
                          ),
                          onPressed: busy
                              ? null
                              : () => edit(snapshot(clues: p.clues + 1)),
                        ),
                      ),
                    const Divider(height: 28, color: _rule),
                    _heading(copy.prompt),
                    const SizedBox(height: 10),
                    for (int i = 0; i < positions.length; i++)
                      _Choice(
                        key: ValueKey('position-$i'),
                        text: positions[i],
                        selected: p.pick == i,
                        glyph: i == 2 ? Icons.edit_outlined : null,
                        letter: i == 0 ? 'A' : 'B',
                        onTap: busy ? null : () => edit(snapshot(pick: i)),
                      ),
                    const SizedBox(height: 14),
                    _writing(
                      controller: argument,
                      label: tr('Tu argumento', 'Your argument'),
                      hint: tr(
                        '¿Qué priorizas y qué coste aceptarías?',
                        'What matters most, and what cost would you accept?',
                      ),
                    ),
                  ] else ...[
                    if (p.complete) ...[
                      _DebatePanel(
                        progress: p,
                        author: round.voices[p.replyTo!].author,
                        openOriginal: () =>
                            openLink(round.voices[p.replyTo!].url),
                        connection: connection,
                        loadingConnection: loadingConnection,
                        controller: debate,
                        blocked: busy,
                        answering: answering,
                        failed: failed,
                        message: debateError,
                        onConfigure: configureDebate,
                        onAsk: askDebate,
                        onChanged: (_) => edit(snapshot()),
                      ),
                      const SizedBox(height: 16),
                      _statement(
                        label: tr('Tu defensa', 'Your defense'),
                        title: positions[p.pick!],
                        text: p.argument,
                        dark: false,
                      ),
                      const SizedBox(height: 10),
                      _statement(
                        label: tr(
                          'Tu réplica a @${round.voices[p.replyTo!].author}',
                          'Your reply to @${round.voices[p.replyTo!].author}',
                        ),
                        text: p.reply,
                        dark: true,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => copyDefense(positions[p.pick!]),
                          style: _textButton(),
                          icon: const Icon(Icons.copy_outlined, size: 17),
                          label: Text(
                            tr('Copiar mi defensa', 'Copy my defense'),
                          ),
                        ),
                      ),
                    ] else
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 12),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        expandedAlignment: Alignment.centerLeft,
                        title: Text(
                          tr('Releer mi defensa', 'Read my defense'),
                          style: _label.copyWith(color: _ink),
                        ),
                        children: [
                          Text(
                            positions[p.pick!],
                            style: _reading.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(p.argument, style: _reading),
                        ],
                      ),
                    if (copy.reveal.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _heading(tr('Lo que ocurrió', 'What happened')),
                      const SizedBox(height: 6),
                      Text(copy.reveal, style: _reading),
                    ],
                    _link(
                      tr(
                        'Leer el artículo original',
                        'Read the original article',
                      ),
                      round.sourceUrl,
                    ),
                    const Divider(height: 20, color: _rule),
                    _heading(
                      tr(
                        'En el hilo de Hacker News',
                        'From the Hacker News thread',
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (copy.debate.isNotEmpty)
                      Text(copy.debate, style: _reading),
                    if (!p.complete)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          tr(
                            'Elige a quién responder.',
                            'Choose whom to reply to.',
                          ),
                          style: _label,
                        ),
                      ),
                    const SizedBox(height: 10),
                    for (final (i, voice) in round.voices.indexed)
                      _VoiceCard(
                        author: voice.author,
                        body: voice.text,
                        live: live,
                        selected: p.replyTo == i,
                        choose: p.complete || busy
                            ? null
                            : () => edit(snapshot(replyTo: i)),
                        readOriginal: () => openLink(voice.url),
                      ),
                    if (!p.complete) ...[
                      const SizedBox(height: 10),
                      _writing(
                        controller: reply,
                        label: p.replyTo == null
                            ? tr('Tu réplica', 'Your reply')
                            : tr(
                                'Tu réplica a @${round.voices[p.replyTo!].author}',
                                'Your reply to @${round.voices[p.replyTo!].author}',
                              ),
                        hint: tr(
                          '¿Qué mantienes o cambiarías de tu decisión?',
                          'What would you keep or change about your decision?',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          'La réplica se guarda en tu partida.',
                          'Your reply stays in your game.',
                        ),
                        style: _label,
                      ),
                    ],
                    _link(
                      tr('Abrir el hilo completo', 'Open the full thread'),
                      round.threadUrl,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _writing({
    required TextEditingController controller,
    required String label,
    required String hint,
  }) => TextField(
    controller: controller,
    readOnly: busy,
    minLines: 3,
    maxLines: 8,
    onChanged: (_) => edit(snapshot()),
    textCapitalization: TextCapitalization.sentences,
    style: _reading,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      alignLabelWithHint: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      filled: true,
      fillColor: const Color(0xFFFCFAF4),
      labelStyle: _label,
      hintStyle: _reading.copyWith(color: _muted),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _rule),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _ink, width: 2),
      ),
    ),
  );

  Widget _link(String text, String url) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () => openLink(url),
      style: _textButton(),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(text),
    ),
  );
}

ButtonStyle _textButton() => TextButton.styleFrom(
  foregroundColor: _ink,
  minimumSize: const Size(48, 48),
  padding: const EdgeInsets.symmetric(horizontal: 3),
  textStyle: _label,
);

Widget _heading(String text) => Semantics(
  header: true,
  child: Text(
    text,
    style: _headline.copyWith(fontSize: 23, letterSpacing: -.4),
  ),
);

Widget _statement({
  required String label,
  String? title,
  required String text,
  required bool dark,
}) {
  final color = dark ? _paper : _ink;
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: dark ? _ink : const Color(0xFFFCFAF4),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: dark ? _ink : _rule),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: _label.copyWith(
            color: dark ? const Color(0xFFFFA47E) : _muted,
          ),
        ),
        const SizedBox(height: 5),
        if (title != null)
          Text(
            title,
            style: _reading.copyWith(color: color, fontWeight: FontWeight.bold),
          ),
        Text(text, style: _reading.copyWith(color: color)),
      ],
    ),
  );
}

class _Choice extends StatelessWidget {
  final String text, letter;
  final bool selected;
  final IconData? glyph;
  final VoidCallback? onTap;
  const _Choice({
    super.key,
    required this.text,
    required this.letter,
    required this.selected,
    required this.onTap,
    this.glyph,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      label: text,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? _ink : const Color(0xFFFCFAF4),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? _ink : _rule),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? _orange : Colors.transparent,
                    border: Border.all(color: selected ? _orange : _rule),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: glyph != null
                      ? Icon(glyph, color: _ink, size: 15)
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            letter,
                            style: _label.copyWith(color: _ink),
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: _reading.copyWith(
                      color: selected ? _paper : _ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 5),
                  const Icon(Icons.check, color: _orange, size: 19),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _VoiceCard extends StatelessWidget {
  final String author, body;
  final bool live, selected;
  final VoidCallback? choose;
  final VoidCallback readOriginal;
  const _VoiceCard({
    required this.author,
    required this.body,
    required this.live,
    required this.selected,
    required this.choose,
    required this.readOriginal,
  });

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? _paper : _ink;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? _ink : _rule),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        color: selected ? _ink : const Color(0xFFFCFAF4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              selected: selected,
              button: choose != null,
              inMutuallyExclusiveGroup: choose != null,
              child: InkWell(
                onTap: choose,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '@$author',
                              style: _reading.copyWith(
                                color: foreground,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (choose != null || selected)
                            Icon(
                              selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: selected ? _orange : _muted,
                              size: 20,
                            ),
                        ],
                      ),
                      Text(
                        live
                            ? tr('Comentario original', 'Original comment')
                            : tr(
                                'Paráfrasis del comentario',
                                'Comment paraphrase',
                              ),
                        style: _label.copyWith(
                          color: selected ? const Color(0xFFD8D5C9) : _muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(body, style: _reading.copyWith(color: foreground)),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton.icon(
                  onPressed: readOriginal,
                  style: _textButton().copyWith(
                    foregroundColor: WidgetStatePropertyAll(foreground),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: Text(
                    tr('Comentario de @$author', 'Comment by @$author'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
