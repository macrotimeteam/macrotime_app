import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';

/// Presentation only. These categories never change a food record or its
/// nutrition. Dish names take precedence over fallback recipe ingredients.
enum FoodIconKind {
  bowl,
  burger,
  pizza,
  fries,
  drink,
  sweet,
  egg,
  fish,
  poultry,
  meat,
  dairy,
  grain,
  fruit,
  vegetable,
  package,
  plate;

  static final _words = [
    (
      burger,
      r'burger|burgers|sandwich|sandwiches|wrap|wraps|taco|tacos|burrito|burritos'
    ),
    (pizza, r'pizza|pizzas|flatbread'),
    (fries, r'fries|french fry|tater tots'),
    (
      bowl,
      r'bowl|bowls|soup|soups|salad|salads|stew|porridge|oatmeal|pasta|noodles|stir-fry|stir fry'
    ),
    (
      drink,
      r'coffee|tea|juice|beverage|beverages|smoothie|smoothies|soda|^water|(?:sparkling|mineral|still|bottled) water|shake|shakes|latte'
    ),
    (
      sweet,
      r'chocolate|cookie|cookies|brownie|brownies|cake|cakes|candy|dessert|ice cream|donut|donuts|pastry|pie'
    ),
    (egg, r'egg|eggs|omelet|omelette|scramble'),
    (
      fish,
      r'fish|salmon|tuna|cod|trout|sardine|sardines|tilapia|shrimp|prawn|prawns|crab|seafood|halibut'
    ),
    (poultry, r'chicken|turkey|duck|poultry|drumstick'),
    (meat, r'beef|pork|bacon|steak|lamb|sausage|sausages|ham|veal|venison'),
    (dairy, r'milk|cheese|yogurt|yoghurt|kefir|curds|cream'),
    (
      grain,
      r'rice|bread|toast|bagel|bagels|oat|oats|wheat|quinoa|cereal|cereals|cracker|crackers|tortilla|tortillas|barley'
    ),
    (
      fruit,
      r'apple|apples|banana|bananas|orange|oranges|berries|berry|strawberr(?:y|ies)|blueberr(?:y|ies)|grapes?|mango|mangoes|pineapple|pears?|peaches?|melons?|kiwi|avocado'
    ),
    (
      vegetable,
      r'vegetables?|broccoli|carrots?|potato(?:es)?|spinach|kale|lettuce|onions?|cucumber|tomato(?:es)?|zucchini|cabbage|beans?|lentils?|tofu|peas|mushrooms?|peppers?|cauliflower'
    ),
  ]
      .map((entry) => (
            entry.$1,
            RegExp('\\b(?:${entry.$2})\\b', caseSensitive: false),
          ))
      .toList(growable: false);

  static FoodIconKind forFood(String name,
      {Iterable<String> ingredients = const [], bool packaged = false}) {
    for (final (kind, pattern) in _words) {
      if (pattern.hasMatch(name)) return kind;
    }
    for (final ingredient in ingredients) {
      for (final (kind, pattern) in _words) {
        if (pattern.hasMatch(ingredient)) return kind;
      }
    }
    return packaged ? package : plate;
  }

  (Color background, Color ink) get colors => switch (this) {
        fruit || sweet || meat || fries => (
            const Color(0xFFF8E6DE),
            const Color(0xFF95452E)
          ),
        burger || pizza || egg || poultry || grain => (
            const Color(0xFFF8EDD7),
            const Color(0xFF7E5318)
          ),
        drink || dairy || fish => (
            const Color(0xFFE4EEED),
            const Color(0xFF345F61)
          ),
        _ => (const Color(0xFFE7EFE4), AppColors.pine),
      };
}

class FoodIcon extends StatelessWidget {
  const FoodIcon({super.key, required this.kind, this.size = 40});

  factory FoodIcon.named(
    String name, {
    Iterable<String> ingredients = const [],
    bool packaged = false,
    double size = 40,
  }) =>
      FoodIcon(
        kind: FoodIconKind.forFood(name,
            ingredients: ingredients, packaged: packaged),
        size: size,
      );

  final FoodIconKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (background, ink) = kind.colors;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(size * .29),
        ),
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _FoodGlyph(kind, ink)),
        ),
      ),
    );
  }
}

class _FoodGlyph extends CustomPainter {
  const _FoodGlyph(this.kind, this.ink);

  final FoodIconKind kind;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width * .16, size.height * .16);
    canvas.scale(size.width * .68 / 32);
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    void line(double x, double y, double toX, double toY) =>
        canvas.drawLine(Offset(x, y), Offset(toX, toY), stroke);
    void circle(double x, double y, double radius) =>
        canvas.drawCircle(Offset(x, y), radius, stroke);
    void rounded(double left, double top, double right, double bottom,
            [double radius = 2]) =>
        canvas.drawRRect(
          RRect.fromLTRBR(left, top, right, bottom, Radius.circular(radius)),
          stroke,
        );

    switch (kind) {
      case FoodIconKind.bowl:
        path
          ..moveTo(4, 15)
          ..lineTo(28, 15)
          ..quadraticBezierTo(26, 26, 16, 26)
          ..quadraticBezierTo(6, 26, 4, 15)
          ..moveTo(12, 9)
          ..quadraticBezierTo(9, 7, 13, 4)
          ..moveTo(20, 9)
          ..quadraticBezierTo(17, 7, 21, 4);
        line(12, 29, 20, 29);
      case FoodIconKind.burger:
        path
          ..moveTo(5, 13)
          ..quadraticBezierTo(5, 5, 16, 5)
          ..quadraticBezierTo(27, 5, 27, 13)
          ..close()
          ..moveTo(4, 20)
          ..lineTo(28, 20)
          ..quadraticBezierTo(28, 26, 24, 26)
          ..lineTo(8, 26)
          ..quadraticBezierTo(4, 26, 4, 20);
        line(6, 16.5, 26, 16.5);
        line(13, 9, 13.6, 9);
        line(19, 9, 19.6, 9);
      case FoodIconKind.pizza:
        path
          ..moveTo(4, 7)
          ..quadraticBezierTo(17, 2, 28, 12)
          ..lineTo(8, 28)
          ..close()
          ..moveTo(5, 11)
          ..quadraticBezierTo(16, 7, 24, 15);
        circle(12, 17, 1.75);
        circle(17, 15, 1.2);
      case FoodIconKind.fries:
        path
          ..moveTo(5, 15)
          ..quadraticBezierTo(16, 21, 27, 15)
          ..lineTo(24, 27)
          ..lineTo(8, 27)
          ..close()
          ..moveTo(9, 16)
          ..lineTo(8, 7)
          ..lineTo(12, 6)
          ..lineTo(14, 17)
          ..moveTo(14, 8)
          ..lineTo(15, 4)
          ..lineTo(19, 5)
          ..lineTo(18, 17)
          ..moveTo(20, 8)
          ..lineTo(25, 9)
          ..lineTo(23, 16);
      case FoodIconKind.drink:
        path
          ..moveTo(7, 12)
          ..lineTo(25, 12)
          ..lineTo(22, 28)
          ..lineTo(10, 28)
          ..close()
          ..moveTo(17, 12)
          ..lineTo(19, 5)
          ..lineTo(24, 4);
        line(5, 12, 27, 12);
        line(10, 17, 22, 17);
      case FoodIconKind.sweet:
        path
          ..moveTo(27, 14)
          ..quadraticBezierTo(21, 13, 21, 7)
          ..quadraticBezierTo(15, 2, 8, 8)
          ..quadraticBezierTo(2, 14, 7, 23)
          ..quadraticBezierTo(14, 32, 23, 25)
          ..quadraticBezierTo(28, 21, 27, 14);
        circle(12, 12, 1);
        circle(10, 19, 1);
        circle(18, 21, 1);
      case FoodIconKind.egg:
        path
          ..moveTo(16, 4)
          ..cubicTo(11, 4, 6, 14, 6, 19)
          ..cubicTo(6, 31, 26, 31, 26, 19)
          ..cubicTo(26, 14, 21, 4, 16, 4)
          ..close()
          ..moveTo(10, 19)
          ..quadraticBezierTo(10, 23, 14, 24);
      case FoodIconKind.fish:
        path
          ..moveTo(3, 16)
          ..quadraticBezierTo(13, 5, 22, 14)
          ..lineTo(29, 9)
          ..lineTo(29, 23)
          ..lineTo(22, 18)
          ..quadraticBezierTo(13, 27, 3, 16)
          ..close()
          ..moveTo(13, 10)
          ..quadraticBezierTo(17, 16, 13, 22);
        circle(9, 15, .8);
      case FoodIconKind.poultry:
        path
          ..moveTo(12, 19)
          ..cubicTo(5, 14, 11, 5, 18, 5)
          ..cubicTo(27, 4, 30, 14, 25, 20)
          ..quadraticBezierTo(22, 23, 17, 22)
          ..lineTo(12, 27)
          ..quadraticBezierTo(8, 31, 7, 26)
          ..quadraticBezierTo(2, 25, 6, 21)
          ..quadraticBezierTo(7, 19, 10, 21)
          ..close()
          ..moveTo(15, 11)
          ..quadraticBezierTo(17, 8, 21, 9);
      case FoodIconKind.meat:
        path
          ..moveTo(26, 11)
          ..cubicTo(21, 3, 16, 9, 11, 9)
          ..cubicTo(2, 9, 2, 23, 10, 25)
          ..cubicTo(17, 27, 30, 21, 26, 11)
          ..close()
          ..moveTo(15, 14)
          ..quadraticBezierTo(22, 11, 22, 16)
          ..quadraticBezierTo(21, 20, 15, 20)
          ..quadraticBezierTo(11, 18, 15, 14);
      case FoodIconKind.dairy:
        path
          ..moveTo(6, 16)
          ..lineTo(21, 6)
          ..quadraticBezierTo(27, 9, 27, 16)
          ..lineTo(27, 26)
          ..lineTo(6, 26)
          ..close();
        line(6, 16, 27, 16);
        circle(12, 21, 1.3);
        circle(21, 22, 1.3);
      case FoodIconKind.grain:
        path
          ..moveTo(8, 27)
          ..lineTo(24, 5)
          ..moveTo(13, 20)
          ..quadraticBezierTo(5, 18, 10, 11)
          ..quadraticBezierTo(16, 13, 13, 20)
          ..quadraticBezierTo(20, 14, 24, 19)
          ..quadraticBezierTo(20, 24, 13, 20)
          ..moveTo(18, 13)
          ..quadraticBezierTo(12, 11, 16, 6)
          ..quadraticBezierTo(20, 7, 18, 13)
          ..quadraticBezierTo(23, 8, 27, 12)
          ..quadraticBezierTo(24, 17, 18, 13);
      case FoodIconKind.fruit:
        path
          ..moveTo(16, 12)
          ..cubicTo(9, 7, 4, 12, 5, 18)
          ..cubicTo(6, 25, 11, 30, 16, 26)
          ..cubicTo(22, 30, 26, 25, 27, 18)
          ..cubicTo(28, 12, 22, 7, 16, 12)
          ..moveTo(16, 11)
          ..quadraticBezierTo(15, 6, 12, 5)
          ..moveTo(17, 8)
          ..quadraticBezierTo(18, 4, 24, 4)
          ..quadraticBezierTo(23, 10, 17, 8);
      case FoodIconKind.vegetable:
        path
          ..moveTo(18, 10)
          ..quadraticBezierTo(27, 11, 22, 19)
          ..quadraticBezierTo(16, 25, 5, 28)
          ..quadraticBezierTo(7, 19, 13, 12)
          ..quadraticBezierTo(15, 9, 18, 10)
          ..moveTo(20, 10)
          ..quadraticBezierTo(20, 6, 17, 4)
          ..moveTo(22, 12)
          ..quadraticBezierTo(25, 8, 28, 7)
          ..moveTo(22, 11)
          ..lineTo(25, 4);
        line(11, 17, 15, 19);
        line(15, 12, 19, 15);
      case FoodIconKind.package:
        rounded(7, 10, 25, 27, 3);
        rounded(8, 5, 24, 10);
        line(7, 15, 25, 15);
        line(12, 20, 20, 20);
      case FoodIconKind.plate:
        circle(16, 16, 11);
        canvas.drawArc(const Rect.fromLTRB(9, 9, 23, 23), -.2, math.pi * 1.45,
            false, stroke);
    }
    canvas.drawPath(path, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FoodGlyph oldDelegate) =>
      kind != oldDelegate.kind || ink != oldDelegate.ink;
}
