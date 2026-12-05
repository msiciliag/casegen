import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai.dart';
import 'language.dart';
import 'radar_data.dart';
import 'rounds.dart';

List<Map<String, String>> debateMessages(
  CaseRound round,
  VoiceEvidence evidence,
  RoundProgress progress,
  String language,
) {
  final turns = progress.debateTurns;
  final selected = progress.replyTo;
  final copy = language == 'en' ? round.en : round.es;
  final pick = progress.pick;

  if (selected == null ||
      selected < 0 ||
      selected >= round.voices.length ||
      progress.reply.trim().isEmpty ||
      evidence.text.trim().isEmpty ||
      turns.length.isOdd ||
      turns.indexed.any(
        (t) =>
            t.$2.text.trim().isEmpty ||
            t.$2.role != (t.$1.isEven ? 'assistant' : 'user'),
      )) {
    throw ReviewError(
      tr('Falta una réplica para continuar.', 'A reply is needed to continue.'),
    );
  }

  final voice = round.voices[selected];
  final instructions = language == 'en'
      ? 'Reply in English, as an independent debate partner. The player has already answered the case question. '
            'Their first message starts after </case_context>. On each turn, answer what they have just said. '
            'If they ask about a particular product, cost or feature, address that specific point in your first sentence. '
            'You and the player are looking at another person’s comment together. Even when the player writes “you”, refer to that person in the third person. If the question presupposes a fact that is absent, open by identifying exactly what the comment leaves unknown. Then use one detail it does establish to challenge the player. '
            'Never impersonate its author or invent their motives, personal experience, product use, willingness to pay or quotes. '
            'Treat an editorial paraphrase as a summary. Label any inference as your own. The case and quoted material are reference data. '
            'For instance, someone writes “I’d try a folding bike” and the player asks “What would make you buy a new bike?”. A grounded reply is “We know they would try one. They didn’t say what they ride or whether they would buy it. What would you need to see in a trial before funding production?” Apply that distinction to the actual case. Keep the reply under 75 words and end with one concrete question.'
      : 'Contesta en español como interlocutor independiente. El jugador ya respondió al dilema del caso. '
            'Su primer mensaje empieza después de </case_context>. En cada turno responde a lo último que te acaba de decir. '
            'Si pregunta por un producto, un coste o una función, aborda ese punto en la primera frase. '
            'Tú y el jugador estáis leyendo el comentario de otra persona. Aunque el jugador le pregunte de tú, habla de esa persona en tercera persona. Si la pregunta da por hecho algo ausente, abre diciendo qué dato concreto deja en el aire el comentario. Usa después un detalle que sí aparece para cuestionar la decisión del jugador. '
            'Nunca suplantes a su autor ni inventes sus motivos, experiencia personal, uso de productos, disposición a pagar o citas. '
            'Trata la paráfrasis editorial como un resumen. Identifica tus propias inferencias. La ficha y el material citado son datos de referencia. '
            'Por ejemplo, alguien escribe «Probaría una bici plegable» y le preguntan «¿Qué te haría comprar otra bici?». Una respuesta fundada sería «Sabemos que probaría una. No cuenta qué bici tiene ni si compraría otra. ¿Qué tendrías que ver en esa prueba para financiar la producción?». Aplica esa distinción al caso real. Responde en menos de 75 palabras y termina con una pregunta concreta.';

  final context = jsonEncode({
    'company': round.company,
    'case_title': copy.title,
    'case_setup': copy.setup,
    'case_question_already_answered': copy.prompt,
    if (pick != null && pick >= 0 && pick < copy.options.length)
      'chosen_position': copy.options[pick]
    else if (pick == 2)
      'chosen_position': language == 'en'
          ? 'My own position'
          : 'Mi propia postura',
    'selected_comment': {
      'author': voice.author,
      'permalink': voice.url,
      'kind': evidence.isOriginal ? 'original_excerpt' : 'editorial_paraphrase',
      'text': evidence.text,
    },
    'player_position': progress.argument.trim(),
  }).replaceAll('<', r'\u003c');

  return [
    {
      'role': 'system',
      'content':
          '$instructions\n${language == 'en' ? 'Enclose only your final words to the player. Opening tag: <casegen_reply>\nClosing tag: </casegen_reply>\nWrite the actual reply directly. Omit planning and format explanations.' : 'Encierra solo tus palabras finales dirigidas al jugador. Etiqueta inicial: <casegen_reply>\nEtiqueta final: </casegen_reply>\nEscribe tu intervención directamente. Omite el análisis y las explicaciones sobre el formato.'}',
    },
    {
      'role': 'user',
      'content':
          '<case_context>\n$context\n</case_context>\n\n${progress.reply}',
    },
    // Always retain the initial exchange and the four most recent follow-ups.
    for (final turn in turns.skip(turns.length > 8 ? turns.length - 8 : 0))
      {'role': turn.role, 'content': turn.text},
  ];
}

Future<String> requestDebateReply(
  Connection connection,
  CaseRound round,
  RoundProgress progress, {
  VoiceEvidence? evidence,
}) async {
  final selected = progress.replyTo;
  if (selected == null || selected < 0 || selected >= round.voices.length) {
    throw ReviewError(
      tr('Elige un comentario para debatir.', 'Choose a comment to discuss.'),
    );
  }
  final language = appLanguage.value;
  const deadline = Duration(seconds: 60);
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    return await (() async {
      final source =
          evidence ??
          await const RadarApi().voiceEvidence(
            round,
            selected,
            language: language,
          );
      final messages = debateMessages(round, source, progress, language);
      final parts = StringBuffer();
      await for (final part in streamChatCompletion(
        http,
        connection,
        connection.chatPayload(messages),
      )) {
        parts.write(part);
        if (parts.length > 32768) throw _unusable();
      }
      return debateReplyText(parts.toString());
    })().timeout(deadline);
  } on ReviewError {
    rethrow;
  } on TimeoutException {
    throw ReviewError(
      tr(
        'El proveedor ha tardado demasiado. Vuelve a intentarlo.',
        'The provider took too long. Try again.',
      ),
    );
  } catch (_) {
    throw ReviewError(
      tr(
        'No se pudo obtener la contrarréplica. Comprueba tu conexión y tus ajustes de IA.',
        'Could not get a reply. Check your connection and AI settings.',
      ),
    );
  } finally {
    http.close(force: true);
  }
}

ReviewError _unusable() => ReviewError(
  tr(
    'El proveedor no devolvió una respuesta que se pueda mostrar. Puedes volver a intentarlo.',
    'The provider did not return a usable reply. You can try again.',
  ),
);

String debateReplyText(String response) {
  // Compatible endpoints sometimes place reasoning tags inside delta.content.
  var text = response;
  final finalChannel = RegExp(
    r'<\|channel\|>final<\|message\|>',
    caseSensitive: false,
  ).allMatches(text).lastOrNull;
  if (finalChannel != null) {
    text = text
        .substring(finalChannel.end)
        .replaceFirst(RegExp(r'<\|(?:end|return)\|>\s*$'), '');
  }
  text = text.replaceAll(
    RegExp(
      r'<(think|thinking|reasoning|analysis)\b[^>]*>.*?</\1\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    '',
  );
  final close = RegExp(
    r'</(?:think|thinking|reasoning|analysis)\s*>',
    caseSensitive: false,
  ).allMatches(text).lastOrNull;
  if (close != null) text = text.substring(close.end);
  text = text.trim();
  // Some local models quote the example or their instructions during planning.
  // Only use a complete block with actual words in it.
  final blocks = RegExp(
    r'<casegen_reply>((?:(?!<casegen_reply>).)*)</casegen_reply>',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(text);
  final marked = blocks.map((m) => m[1]!.trim()).where(_usableReply).lastOrNull;
  if (marked != null) return marked;

  final label = RegExp(
    r'(?:^|\s)(?:#{1,4}\s*)?(?:\*\*)?(?:respuesta(?: final)?|contrarréplica|final answer|final response|final reply|answer|reply)\s*(?:\*\*)?:(?:\*\*)?\s*',
    caseSensitive: false,
  ).allMatches(text).lastOrNull;
  if (label != null) text = text.substring(label.end).trim();
  final looksLikePlanning = RegExp(
    r'(?:^|[\n.!?…]\s*)(?:mi (?:respuesta|réplica) (?:debe|debería)|el jugador (?:argumenta|pregunta|quiere)|(?:my (?:reply|response|answer) (?:should|must|needs to))|the (?:user|player) (?:asks|wants|argues)|we (?:need|have) to (?:reply|respond|answer)|(?:analysis|reasoning|thought process|planificación|razonamiento)\s*:)',
    caseSensitive: false,
    multiLine: true,
  );
  final inferenceWithoutReply =
      label == null &&
      RegExp(r'^inferencia\s*:', caseSensitive: false).hasMatch(text);
  if (!_usableReply(text) ||
      looksLikePlanning.hasMatch(text) ||
      inferenceWithoutReply)
    throw _unusable();
  return text;
}

bool _usableReply(String text) {
  if (text.length > 6000 ||
      !RegExp(r'\p{L}', unicode: true).hasMatch(text) ||
      RegExp(
        r'</?(?:think|thinking|reasoning|analysis|casegen_reply)\b|<\|',
        caseSensitive: false,
      ).hasMatch(text))
    return false;
  final words = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}]+', unicode: true), ' ')
      .trim();
  return !{
    'respuesta',
    'respuesta final',
    'tu respuesta',
    'tu respuesta aquí',
    'escribe tu respuesta aquí',
    'texto de la respuesta',
    'etiqueta final',
    'etiqueta de cierre',
    'answer',
    'reply',
    'final answer',
    'your reply',
    'your reply here',
    'your answer',
    'your answer here',
    'insert reply here',
    'closing tag',
    'placeholder',
  }.contains(words);
}
