import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/app/account_data.dart';
import 'package:macro_time/app/home_shell.dart';
import 'package:macro_time/app/macro_time_app.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_screen.dart';
import 'package:macro_time/features/auth/presentation/sign_in_screen.dart';

class AccountApp extends StatefulWidget {
  const AccountApp({super.key});

  @override
  State<AccountApp> createState() => _AccountAppState();
}

class _AccountAppState extends State<AccountApp> {
  late Future<FirebaseAuth> _auth = _initialize();

  Future<FirebaseAuth> _initialize() async {
    await FirebaseCoachClient.initialize();
    return FirebaseAuth.instance;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FirebaseAuth>(
        future: _auth,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return MacroTimeApp(
              home: _AccountStatus(
                message: 'Could not connect to MacroTime.',
                retry: () => setState(() => _auth = _initialize()),
              ),
            );
          }
          if (snapshot.data case final auth?) return _AccountSession(auth);
          return const MacroTimeApp(home: _AccountStatus());
        },
      );
}

class _AccountSession extends StatefulWidget {
  const _AccountSession(this.auth);
  final FirebaseAuth auth;

  @override
  State<_AccountSession> createState() => _AccountSessionState();
}

class _AccountSessionState extends State<_AccountSession> {
  late Stream<User?> _authChanges = widget.auth.authStateChanges();

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
        stream: _authChanges,
        builder: (_, session) {
          if (session.hasError) {
            return MacroTimeApp(
              home: _AccountStatus(
                message: 'Could not check your sign-in.',
                retry: () => setState(
                    () => _authChanges = widget.auth.authStateChanges()),
              ),
            );
          }
          if (session.connectionState == ConnectionState.waiting) {
            return const MacroTimeApp(home: _AccountStatus());
          }
          final user = session.data;
          // Recreate the navigator on account changes so no private route,
          // dialog, or pending screen survives into another account.
          return MacroTimeApp(
            key: ValueKey(user?.uid),
            home: user == null
                ? SignInScreen(auth: widget.auth)
                : _AccountHome(user: user, signOut: widget.auth.signOut),
          );
        },
      );
}

class _AccountHome extends StatefulWidget {
  const _AccountHome({required this.user, required this.signOut});
  final User user;
  final Future<void> Function() signOut;

  @override
  State<_AccountHome> createState() => _AccountHomeState();
}

class _AccountHomeState extends State<_AccountHome> {
  late final _data = AccountData(widget.user.uid, FirebaseFirestore.instance);
  late Future<bool> _onboarded = _data.isSetupComplete();

  Future<void> _save(NutritionGoalAssessment assessment) async {
    await _data.profile.saveGoalAssessment(widget.user.uid, assessment);
    await _complete();
  }

  Future<void> _complete() async {
    await _data.completeSetup();
    if (mounted) setState(() => _onboarded = Future.value(true));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: _onboarded,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return _AccountStatus(
              message: 'Could not load your saved setup.',
              retry: () => setState(() => _onboarded = _data.isSetupComplete()),
              signOut: widget.signOut,
            );
          }
          if (!snapshot.hasData) return const _AccountStatus();
          if (!snapshot.data!) {
            return GoalSetupScreen(
                save: _save,
                onboardingSignOut: widget.signOut,
                skipOnboarding: _complete);
          }
          return HomeShell(
            account: _data,
            accountLabel: widget.user.email ?? widget.user.phoneNumber,
            signOut: widget.signOut,
          );
        },
      );
}

class _AccountStatus extends StatelessWidget {
  const _AccountStatus({this.message, this.retry, this.signOut});
  final String? message;
  final VoidCallback? retry;
  final Future<void> Function()? signOut;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message == null)
                  const CircularProgressIndicator(
                      semanticsLabel: 'Loading MacroTime')
                else ...[
                  Text(message!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: retry, child: const Text('Retry')),
                  if (signOut != null)
                    TextButton(
                        onPressed: signOut, child: const Text('Sign out')),
                ],
              ],
            ),
          ),
        ),
      );
}
