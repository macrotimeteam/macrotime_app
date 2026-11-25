import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/profile/data/local_food_repository.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';
import 'package:macro_time/features/profile/presentation/food_search_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final LocalProfileRepository repository = LocalProfileRepository();

  static final LocalFoodRepository foodRepository = LocalFoodRepository();

  final String userId = LocalProfileRepository.localUserId;

  final TextEditingController allergiesController = TextEditingController();
  final TextEditingController preferencesController = TextEditingController();
  final TextEditingController likesController = TextEditingController();
  final TextEditingController dislikesController = TextEditingController();

  final TextEditingController caloriesController = TextEditingController();
  final TextEditingController proteinController = TextEditingController();
  final TextEditingController carbsController = TextEditingController();
  final TextEditingController fatController = TextEditingController();

  bool allergiesEstablished = false;
  bool dietaryPreferencesEstablished = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  List<String> makeList(String text) {
    return UserFoodProfile.cleanList(text.split(','));
  }

  Future<void> loadProfile() async {
    try {
      UserFoodProfile? profile = await repository.getFoodProfile(userId);
      NutritionGoals? goals = await repository.getNutritionGoals(userId);

      if (!mounted) return;

      setState(() {
        if (profile != null) {
          allergiesController.text = profile.allergies.join(', ');
          preferencesController.text = profile.dietaryPreferences.join(', ');
          likesController.text = profile.likes.join(', ');
          dislikesController.text = profile.dislikes.join(', ');

          allergiesEstablished = profile.allergiesEstablished;
          dietaryPreferencesEstablished = profile.dietaryPreferencesEstablished;
        }

        if (goals != null) {
          caloriesController.text = goals.calories.toString();
          proteinController.text = goals.protein.toString();
          carbsController.text = goals.carbs.toString();
          fatController.text = goals.fat.toString();
        }
      });
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load saved profile')),
      );
    }
  }

  Future<void> saveProfile() async {
    double? calories = double.tryParse(caloriesController.text.trim());
    double? protein = double.tryParse(proteinController.text.trim());
    double? carbs = double.tryParse(carbsController.text.trim());
    double? fat = double.tryParse(fatController.text.trim());

    if (calories == null || protein == null || carbs == null || fat == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter valid nutrition goals')),
      );
      return;
    }

    if (calories < 0 ||
        calories > 100000 ||
        !calories.isFinite ||
        protein < 0 ||
        protein > 100000 ||
        !protein.isFinite ||
        carbs < 0 ||
        carbs > 100000 ||
        !carbs.isFinite ||
        fat < 0 ||
        fat > 100000 ||
        !fat.isFinite) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nutrition goals must be between 0 and 100000'),
        ),
      );
      return;
    }

    setState(() {
      saving = true;
    });

    UserFoodProfile profile = UserFoodProfile(
      allergiesEstablished: allergiesEstablished,
      allergies: makeList(allergiesController.text),
      dietaryPreferencesEstablished: dietaryPreferencesEstablished,
      dietaryPreferences: makeList(preferencesController.text),
      likes: makeList(likesController.text),
      dislikes: makeList(dislikesController.text),
    );

    NutritionGoals goals = NutritionGoals(
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
    );

    try {
      await repository.saveFoodProfile(userId, profile);
      await repository.saveNutritionGoals(userId, goals);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved')),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save profile')),
      );
    } finally {
      if (mounted) {
        setState(() {
          saving = false;
        });
      }
    }
  }

  Widget sectionTitle(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Row(
        children: [
          Icon(icon, color: AppColors.pine),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: AppFonts.sectionHeading.copyWith(
                color: AppColors.charcoal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget inputField(
    String label,
    TextEditingController controller, {
    bool number = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          hintText: number ? '0' : 'Separate items with commas',
          filled: true,
          fillColor: Colors.white,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget integrationItem(String title, IconData icon) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: AppColors.sage),
      title: Text(title),
      subtitle: const Text('Coming later'),
      trailing: const Icon(Icons.lock_outline),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.light,
      child: SafeArea(
        child: Scaffold(
          backgroundColor: AppColors.ivory,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Profile',
                  style: AppFonts.sectionHeading.copyWith(
                    color: AppColors.pine,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Manage your food preferences and daily nutrition goals.',
                  style: AppFonts.body.copyWith(
                    color: AppColors.charcoal,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => FoodSearchScreen(
                            repository: foodRepository,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.search),
                    label: const Text('Search Food Database'),
                  ),
                ),
                sectionTitle('Food Preferences', Icons.restaurant_outlined),
                SwitchListTile(
                  title: const Text('I have answered my allergy preferences'),
                  value: allergiesEstablished,
                  activeThumbColor: AppColors.pine,
                  onChanged: (value) {
                    setState(() {
                      allergiesEstablished = value;
                    });
                  },
                ),
                inputField('Allergies', allergiesController),
                SwitchListTile(
                  title: const Text('I have answered my dietary preferences'),
                  value: dietaryPreferencesEstablished,
                  activeThumbColor: AppColors.pine,
                  onChanged: (value) {
                    setState(() {
                      dietaryPreferencesEstablished = value;
                    });
                  },
                ),
                inputField('Dietary Preferences', preferencesController),
                inputField('Foods I Like', likesController),
                inputField('Foods I Dislike', dislikesController),
                sectionTitle('Daily Nutrition Goals', Icons.flag_outlined),
                inputField('Calories (kcal)', caloriesController, number: true),
                inputField('Protein (g)', proteinController, number: true),
                inputField('Carbs (g)', carbsController, number: true),
                inputField('Fat (g)', fatController, number: true),
                sectionTitle('Integrations', Icons.extension_outlined),
                integrationItem('Apple Health', Icons.favorite_outline),
                integrationItem('Calendar', Icons.calendar_month_outlined),
                integrationItem('App Permissions', Icons.settings_outlined),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: saving ? null : saveProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pine,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(saving ? 'Saving...' : 'Save Profile'),
                  ),
                ),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    allergiesController.dispose();
    preferencesController.dispose();
    likesController.dispose();
    dislikesController.dispose();
    caloriesController.dispose();
    proteinController.dispose();
    carbsController.dispose();
    fatController.dispose();
    super.dispose();
  }
}
