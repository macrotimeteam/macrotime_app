import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:macro_time/core/firebase/account_store.dart';
import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/data/firestore_food_repository.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';

class AccountData {
  AccountData(this.uid, this._firestore);

  final String uid;
  final FirebaseFirestore _firestore;

  AccountStore _open(String name) => AccountStore(
      _firestore.collection('users').doc(uid).collection('app_data').doc(name));

  DocumentReference<Map<String, dynamic>> get _setup => _firestore
      .collection('users')
      .doc(uid)
      .collection('onboarding')
      .doc('initial');

  Future<bool> isSetupComplete() async =>
      (await _setup.get()).data()?['complete'] == true ||
      (await profile.getGoalAssessment(uid)) != null;

  Future<void> completeSetup() => _setup.set({'complete': true});

  Future<void>? _foodPreferenceSync;

  Future<void> _syncCoachFoodPreferences() async {
    try {
      await (_foodPreferenceSync ??= FirebaseFunctions.instanceFor(
              region: 'us-central1')
          .httpsCallable('syncCoachFoodPreferences',
              options:
                  HttpsCallableOptions(timeout: const Duration(seconds: 30)))
          .call<Object?>());
    } on FirebaseFunctionsException catch (error) {
      _foodPreferenceSync = null;
      // A cached profile can still open while the migration service is offline.
      if (error.code != 'unavailable' && error.code != 'deadline-exceeded') {
        rethrow;
      }
    } catch (_) {
      _foodPreferenceSync = null;
      rethrow;
    }
  }

  late final profile = LocalProfileRepository(
    openAccountStore: _open,
    syncCoachFoodPreferences: _syncCoachFoodPreferences,
  );
  late final tracking = DailyTrackingRepository(openAccountStore: _open);
  late final meals = MealLogRepository(_open('meals'));
  late final kitchen = KitchenRepository(_open('kitchen'));
  late final grocery = GroceryRepository(_open('grocery'));
  late final planGroceries = PlanGrocerySync(
    openMeals: () async => meals,
    kitchen: kitchen,
    grocery: grocery,
  );
  late final chats =
      CoachChatRepository(open: () async => _open('coach_chats'));
  late final foods =
      FirestoreFoodRepository(firestore: _firestore, userId: uid);
  late final coachMeals = CoachMealLog(
      open: () async => meals,
      profile: profile,
      tracking: tracking,
      planGroceries: planGroceries,
      userId: uid);
}
