import 'package:flutter_test/flutter_test.dart';

import 'package:argus/app_links.dart';

import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('official site uses the public LP URL', () {
    expect(
      officialSiteUrl,
      'https://argus-lp.vercel.app/',
    );
  });

  test('privacy policy uses the public non-editable URL', () {
    expect(
      privacyPolicyUrl,
      'https://argus-lp.vercel.app/privacy.html',
    );
  });

  tearDown(() async {
    await clearUrlLauncherMock();
  });

  test('openOfficialSite launches external official site URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openOfficialSite();

    expect(launched, isTrue);
    expect(calls, isNotEmpty);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains(officialSiteUrl)),
      isTrue,
    );
  });

  test('openPrivacyPolicy launches external privacy policy URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openPrivacyPolicy();

    expect(launched, isTrue);
    expect(calls, isNotEmpty);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains(privacyPolicyUrl)),
      isTrue,
    );
  });

  test('openContactEmail launches mailto URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openContactEmail();

    expect(launched, isTrue);
    expect(calls, isNotEmpty);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains('mailto:$contactEmail')),
      isTrue,
    );
  });

  test('openContactPage launches external contact page URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openContactPage();

    expect(launched, isTrue);
    expect(calls, isNotEmpty);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains(contactPageUrl)),
      isTrue,
    );
  });

  test('openGarminConnectIqStore launches Connect IQ Store URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openGarminConnectIqStore();

    expect(launched, isTrue);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains(garminConnectIqStoreUrl)),
      isTrue,
    );
  });

  test('openGarminUsageGuide launches LP Garmin guide URL', () async {
    final calls = await mockUrlLauncher(launchResult: true);

    final launched = await openGarminUsageGuide();

    expect(launched, isTrue);
    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains(garminUsageGuideUrl)),
      isTrue,
    );
  });
}
