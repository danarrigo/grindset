import 'package:url_launcher/url_launcher.dart';

Future<bool> openInBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

/// Public distribution only. Never put GitHub or Supabase admin tokens here.
abstract final class AppLinks {
  static final confirmation = Uri.parse('https://grindset.now/confirmed/');
  static final resetPassword = Uri.parse(
    'https://grindset.now/reset-password/',
  );
  static final updateFeed = Uri.parse('https://grindset.now/latest.json');
  static final releases = Uri.parse(
    'https://github.com/danarrigo/grindset-releases/releases',
  );
  static final playListing = Uri.parse(
    'https://play.google.com/store/apps/details?id=app.grindset',
  );
}
