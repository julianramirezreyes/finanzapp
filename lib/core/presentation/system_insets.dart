import 'package:flutter/material.dart';

/// Bottom system inset: the Android 3-button navigation bar (~48dp), the
/// gesture bar (~24dp) or the iOS home indicator. With edge-to-edge enforced
/// (targetSdk 35+), the window draws behind that bar, so anything anchored to
/// the bottom of the screen must leave this much room.
///
/// Uses [MediaQueryData.padding], which already drops to 0 while the keyboard
/// is open, and which a parent [SafeArea] or a [Scaffold.bottomNavigationBar]
/// already consumes — so adding it never double-pads those cases.
double systemBottomInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom;

/// Space a standard [FloatingActionButton] occupies above the bottom edge
/// (56dp button + 16dp margin) plus a small gap, so the last scroll item can
/// be scrolled clear of it.
const double kFabScrollClearance = 56 + 16 + 8;

/// Returns [padding] with the bottom system inset (and, when [fab] is true,
/// [kFabScrollClearance]) added to its bottom.
///
/// A scroll view that sets an explicit `padding` does NOT add
/// `MediaQuery.padding` automatically (only a null padding does), and
/// [SingleChildScrollView], [CustomScrollView] and shrink-wrapped lists never
/// do. Wrap their padding with this helper.
EdgeInsets scrollPaddingWithBottomInset(
  BuildContext context,
  EdgeInsetsGeometry padding, {
  bool fab = false,
}) {
  final resolved = padding.resolve(Directionality.maybeOf(context));
  return resolved.copyWith(
    bottom:
        resolved.bottom +
        systemBottomInset(context) +
        (fab ? kFabScrollClearance : 0),
  );
}
