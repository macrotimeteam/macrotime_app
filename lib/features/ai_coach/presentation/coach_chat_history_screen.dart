import 'package:flutter/material.dart';
import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';

class CoachChatHistoryScreen extends StatefulWidget {
  const CoachChatHistoryScreen({super.key, required this.coach});
  final CoachController coach;

  @override
  State<CoachChatHistoryScreen> createState() => _CoachChatHistoryScreenState();
}

class _CoachChatHistoryScreenState extends State<CoachChatHistoryScreen> {
  bool _working = false;

  Future<void> _open(CoachChat chat) async {
    if (_working) return;
    final coach = widget.coach;
    if (coach.activeChatId != chat.id &&
        coach.backgroundPlanning &&
        !await confirmLeavingPlan(context)) return;
    if (!mounted) return;
    setState(() => _working = true);
    final opened = await coach.openChat(chat.id);
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop(true);
    } else {
      _showError('Could not open chat. Try again.');
    }
  }

  Future<void> _delete(CoachChat chat) async {
    if (_working) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this chat?'),
        content: Text(chat.title, maxLines: 3, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete chat')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _working = true);
    final deleted = await widget.coach.deleteChat(chat.id);
    if (!mounted) return;
    if (deleted) {
      setState(() => _working = false);
    } else {
      _showError('Could not delete chat. Try again.');
    }
  }

  void _showError(String message) {
    setState(() => _working = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Chat history')),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: widget.coach,
            builder: (context, _) {
              final coach = widget.coach;
              final chats = coach.chats;
              if (chats.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(coach.historyUnavailable
                      ? 'Chat history is unavailable.'
                      : 'No past chats yet.'),
                );
              }
              final dates = MaterialLocalizations.of(context);
              return ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: chats.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final chat = chats[index];
                  final current = coach.activeChatId == chat.id;
                  return ListTile(
                    selected: current,
                    leading: Icon(current
                        ? Icons.chat_bubble
                        : Icons.chat_bubble_outline),
                    title: Text(chat.title,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle:
                        Text(dates.formatMediumDate(chat.updatedAt.toLocal())),
                    onTap: _working || !coach.canResetChat
                        ? null
                        : () => _open(chat),
                    trailing: IconButton(
                      tooltip: 'Delete chat',
                      onPressed: _working || (current && !coach.canResetChat)
                          ? null
                          : () => _delete(chat),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
}

Future<bool> confirmLeavingPlan(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Switch chats?'),
        content: const Text(
            'The current meal plan is still generating. Switching chats will stop it.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep working')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Switch chats')),
        ],
      ),
    ) ??
    false;
