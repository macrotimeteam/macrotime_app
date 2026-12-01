import 'dart:async';

import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';

class GoalChatBubble extends StatelessWidget {
  const GoalChatBubble(this.text, {super.key, this.reply = false});
  final String text;
  final bool reply;

  @override
  Widget build(BuildContext context) => Align(
        alignment: reply ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 540),
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
          decoration: BoxDecoration(
            color: reply ? AppColors.pine : Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
          child: reply
              ? Text(text, style: const TextStyle(color: Colors.white))
              : CoachResponseText(text),
        ),
      );
}

class GoalSetupChat extends StatefulWidget {
  const GoalSetupChat({
    super.key,
    required this.client,
    required this.topic,
    this.options = const {},
    this.onUseOption,
  });
  final CoachClient client;
  final String topic;
  final Map<String, String> options;
  final ValueChanged<String>? onUseOption;

  @override
  State<GoalSetupChat> createState() => _GoalSetupChatState();
}

class _GoalSetupChatState extends State<GoalSetupChat> {
  final _input = TextEditingController();
  final _messages = <CoachMessage>[];
  StreamSubscription<CoachEvent>? _reply;
  String _partial = '';
  String? _error, _suggestion;
  bool _waiting = false;

  @override
  void dispose() {
    _reply?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final question = _input.text.trim();
    if (_waiting || question.isEmpty) return;
    _input.clear();
    FocusScope.of(context).unfocus();
    final history = List<CoachMessage>.of(_messages);
    setState(() {
      _waiting = true;
      _error = null;
      _suggestion = null;
      _partial = '';
      _messages.add(CoachMessage(
          id: _messages.length, role: CoachRole.user, text: question));
    });
    var received = false;
    final selectedOptions = widget.options.entries
        .map((option) => '${option.key}: ${option.value}')
        .join(' / ');
    final optionPrompt = widget.options.isEmpty
        ? ''
        : 'Available choices: $selectedOptions. If the description clearly supports one, '
            'end with a separate line NEXT_CHOICE=<choice key>. Otherwise give help without a choice.\n';
    _reply = widget.client
        .reply(
          'I am answering this MacroTime nutrition setup question: "${widget.topic}"\n'
          'Please explain the input or options briefly. The app calculates and saves the goals.\n'
          '${optionPrompt}My question: $question',
          history,
          const CoachContext(),
        )
        .timeout(const Duration(seconds: 45))
        .listen(
          (event) {
            if (!mounted || received) return;
            setState(() {
              switch (event.kind) {
                case CoachEventKind.status:
                  break;
                case CoachEventKind.delta:
                  _partial += event.text;
                case CoachEventKind.answer:
                  received = true;
                  _waiting = false;
                  _partial = '';
                  final marker = RegExp(
                    r'^\s*`?NEXT_CHOICE\s*=\s*<?([a-zA-Z]+)>?`?\s*$',
                    multiLine: true,
                    caseSensitive: false,
                  );
                  final proposed =
                      marker.firstMatch(event.text)?[1]?.toLowerCase();
                  _suggestion = widget.options.keys
                      .where((key) => key.toLowerCase() == proposed)
                      .firstOrNull;
                  final visible = event.text.replaceAll(marker, '').trim();
                  _messages.add(CoachMessage(
                    id: _messages.length,
                    role: CoachRole.assistant,
                    text: visible.isEmpty
                        ? (widget.options[_suggestion] ?? event.text)
                        : visible,
                  ));
              }
            });
          },
          cancelOnError: true,
          onError: (Object error) {
            if (!mounted || received) return;
            _error = error is CoachFailure
                ? error.message
                : 'Coach couldn’t reply. Try again.';
            _finish();
          },
          onDone: () {
            if (!mounted || received) return;
            _error = 'Coach’s reply was interrupted. Try again.';
            _finish();
          },
        );
  }

  void _finish() => setState(() {
        _waiting = false;
        _partial = '';
        if (_error != null && _messages.lastOrNull?.role == CoachRole.user) {
          final unanswered = _messages.removeLast();
          _input.text = unanswered.text;
        }
      });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final message in _messages)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GoalChatBubble(message.text,
                  reply: message.role == CoachRole.user),
            ),
          if (_suggestion case final proposed?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                onPressed: () {
                  widget.onUseOption?.call(proposed);
                  setState(() => _suggestion = null);
                },
                child: Text('Use ${widget.options[proposed]}'),
              ),
            ),
          if (_waiting)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GoalChatBubble(_partial.isEmpty ? 'Thinking…' : _partial),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  maxLength: 450,
                  decoration: const InputDecoration(
                    labelText: 'Ask about this question',
                    counterText: '',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send question',
                onPressed: _waiting ? null : _send,
                icon: const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ],
      );
}
