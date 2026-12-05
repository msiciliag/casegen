part of 'round_player.dart';

class _DebatePanel extends StatelessWidget {
  final RoundProgress progress;
  final String author;
  final Connection? connection;
  final TextEditingController controller;
  final bool loadingConnection, blocked, answering, failed;
  final String? message;
  final VoidCallback openOriginal, onConfigure, onAsk, onSaveReply, onRetrySave;
  final ValueChanged<String> onChanged;

  const _DebatePanel({
    required this.progress,
    required this.author,
    required this.connection,
    required this.controller,
    required this.loadingConnection,
    required this.blocked,
    required this.answering,
    required this.failed,
    required this.message,
    required this.openOriginal,
    required this.onConfigure,
    required this.onAsk,
    required this.onSaveReply,
    required this.onRetrySave,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final turns = progress.debateTurns;
    final count = turns.where((t) => t.role == 'assistant').length;
    final writing = turns.lastOrNull?.role == 'assistant';
    final canAsk =
        !blocked &&
        !answering &&
        !failed &&
        (!writing || controller.text.trim().isNotEmpty);
    final waitingForAnswer = progress.debatePending && !answering;
    final provider = connection;
    final askLabel = waitingForAnswer
        ? tr('Volver a solicitar este turno', 'Request this turn again')
        : writing
        ? tr('Responder y pedir otro turno', 'Reply and request another turn')
        : count == 0
        ? tr('Pedir un contraargumento', 'Get a counterargument')
        : tr('Pedir otro contraargumento', 'Get another counterargument');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: _ink),
        color: const Color(0xFFFCFAF4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.forum_outlined, color: _ink, size: 21),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    tr('Simulación con IA', 'AI simulation'),
                    style: _headline.copyWith(fontSize: 23, letterSpacing: -.4),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'La IA responderá a tu réplica a partir del comentario de @$author. Tienes hasta tres turnos para defender tu decisión.',
              'The AI will respond to your reply using @$author’s comment. You have up to three turns to defend your decision.',
            ),
            style: _reading,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: openOriginal,
              style: _textButton(),
              icon: const Icon(Icons.open_in_new, size: 15),
              label: Text(
                tr('Ver comentario de @$author', 'View @$author’s comment'),
              ),
            ),
          ),
          for (final (i, turn) in turns.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Semantics(
                liveRegion: i == turns.length - 1 && turn.role == 'assistant',
                child: _statement(
                  label: turn.role == 'assistant'
                      ? tr('Contraargumento de la IA', 'AI counterargument')
                      : tr('Tu respuesta', 'Your response'),
                  text: turn.text,
                  dark: turn.role == 'assistant',
                ),
              ),
            ),
          if (count > 0)
            Text(
              tr(
                'Turno $count de 3',
                'Turn $count of 3',
              ),
              style: _label,
            ),
          if (writing) ...[
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              readOnly: blocked || answering,
              minLines: 2,
              maxLines: 6,
              onChanged: onChanged,
              style: _reading,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: count < 3
                    ? tr('Tu respuesta', 'Your response')
                    : tr('Tu respuesta final', 'Your final response'),
                alignLabelWithHint: true,
                floatingLabelBehavior: FloatingLabelBehavior.always,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
          if (answering)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  tr('Esperando al proveedor…', 'Waiting for the provider…'),
                  style: _label,
                ),
              ),
            ),
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(message!, style: _reading),
              ),
            ),
          if (failed)
            TextButton(
              onPressed: blocked ? null : onRetrySave,
              child: Text(
                tr('Reintentar solo el guardado', 'Retry saving locally'),
              ),
            ),
          if (!answering && !failed && count < 3) ...[
            const SizedBox(height: 6),
            if (loadingConnection)
              Text(
                tr('Comprobando conexión…', 'Checking connection…'),
                style: _label,
              )
            else if (provider == null)
              OutlinedButton.icon(
                onPressed: blocked ? null : onConfigure,
                icon: const Icon(Icons.key, size: 17),
                label: Text(
                  tr('Conectar mi proveedor de IA', 'Connect my AI provider'),
                ),
              )
            else ...[
              if (waitingForAnswer)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    tr(
                      'La solicitud anterior pudo llegar al proveedor. Reenviarla puede generar otro cargo.',
                      'The previous request may have reached your provider. Sending again may incur another charge.',
                    ),
                    style: _reading,
                  ),
                ),
              Text(
                tr(
                  'Al pedir un turno envías el caso, el comentario, tu defensa y este intercambio a ${provider.url.authority} (${provider.model}).',
                  'Requesting a turn sends the case, comment, your defense and this exchange to ${provider.url.authority} (${provider.model}).',
                ),
                style: _label,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: _ink,
                  foregroundColor: _paper,
                  disabledBackgroundColor: const Color(0xFFE0DDD3),
                  disabledForegroundColor: _muted,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: canAsk ? onAsk : null,
                icon: const Icon(Icons.forum_outlined, size: 17),
                label: Text(askLabel),
              ),
            ],
          ],
          if (writing && !answering && !failed)
            TextButton(
              onPressed: blocked || controller.text.trim().isEmpty
                  ? null
                  : onSaveReply,
              child: Text(
                tr(
                  'Guardar mi respuesta en el cuaderno',
                  'Save my response to the notebook',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
