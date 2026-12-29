import 'package:url_launcher/url_launcher.dart';

const String officialSiteUrl = 'https://argus-lp.vercel.app/';
const String privacyPolicyUrl = 'https://argus-lp.vercel.app/privacy.html';
const String contactPageUrl = 'https://argus-lp.vercel.app/contact';
const String contactEmail = 'yamada.orien@gmail.com';
const String garminConnectIqStoreUrl =
    'https://apps.garmin.com/apps/f1c244ce-871e-4d20-9d69-da552afdd38a';
const String garminUsageGuideUrl =
    'https://argus-lp.vercel.app/usage?device=garmin';

Future<bool> openOfficialSite() {
  return launchUrl(
    Uri.parse(officialSiteUrl),
    mode: LaunchMode.externalApplication,
  );
}

Future<bool> openGarminConnectIqStore() {
  return launchUrl(
    Uri.parse(garminConnectIqStoreUrl),
    mode: LaunchMode.externalApplication,
  );
}

Future<bool> openGarminUsageGuide() {
  return launchUrl(
    Uri.parse(garminUsageGuideUrl),
    mode: LaunchMode.externalApplication,
  );
}

Future<bool> openPrivacyPolicy() {
  return launchUrl(
    Uri.parse(privacyPolicyUrl),
    mode: LaunchMode.externalApplication,
  );
}

Future<bool> openContactEmail() {
  return launchUrl(
    Uri(
      scheme: 'mailto',
      path: contactEmail,
    ),
    mode: LaunchMode.externalApplication,
  );
}

Future<bool> openContactPage() {
  return launchUrl(
    Uri.parse(contactPageUrl),
    mode: LaunchMode.externalApplication,
  );
}
