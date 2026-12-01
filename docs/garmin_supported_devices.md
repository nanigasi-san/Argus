# GARMIN Data Field の対象機種とセットアップ

ARGUS Data Fieldは、Connect IQ API 3.2.0以上でData Fieldとスマホからのバックグラウンド受信を使えるスマートウォッチを配布対象にする。リポジトリではForerunner 170 / 170 Music、Venu、Instinctなど119製品IDを登録している。Forerunner 55 / ForeAthlete 55で実機テストを実施した。他の機種は試験対応で、転送、表示、音、振動は実機未検証。

API下限の3.2.0は、[スマホからのバックグラウンド受信](https://developer.garmin.com/connect-iq/api-docs/Toybox/Background.html#registerForPhoneAppMessageEvent-instance_function)と、その処理内での[Storageの書き込み・削除](https://developer.garmin.com/connect-iq/api-docs/Toybox/Application/Storage.html#setValue-instance_function)に必要なバージョン。

インストールできる機種は[Connect IQ StoreのARGUSページ](https://apps.garmin.com/apps/f1c244ce-871e-4d20-9d69-da552afdd38a)の「対応デバイス」で確認できる。リポジトリ上の配布対象は[manifest.xml](../garmin/argus-data-field/manifest.xml)に製品IDで記載している。製品IDと販売名の対応は[Garmin公式の端末リファレンス](https://developer.garmin.com/connect-iq/device-reference/)を参照。1つの製品IDに複数の販売名が対応する場合がある。

画像付きの詳しい手順は[GARMIN初心者ガイド](guides/garmin.md)を参照。

## 初回セットアップ

1. 時計をGarmin Connectとペアリングし、ARGUS Data Fieldを時計にインストールする。
2. 時計の通常のRunのデータ画面にARGUS Data Fieldを追加し、一度表示する。これでバックグラウンド受信を登録する。
3. スマホのARGUSでGeoJSONファイルまたはQRを読み込み、「GARMINに送る」を開く。iPhoneでは「時計を変更」を押して共有する時計を選び、ARGUSに戻る。Androidではペアリング済み時計を検索する。
4. 接続済みの時計を選んで送信する。時計の保存・照合ACKを受けた場合だけ完了と表示する。未接続、Data Field未導入、送信失敗、ACK不一致・タイムアウトは再接続／再送して確認する。
5. 競技中は通常のRunを開始する。転送済みデータの有効期限内なら、判定と警告はスマホなしで動作する。

iPhoneの転送はARGUSを開いた状態で行う。Garmin公式[iOS Companion SDK 1.8.0](https://github.com/garmin/connectiq-companion-app-sdk-ios/tree/1.8.0)をXcodeのSwift Packageとして取得する。Garmin Connectは初回の時計選択とData Fieldのインストールに使い、iPhoneから時計への送信はBLEで行う。[GarminのiOS SDK手順](https://github.com/garmin/connectiq-companion-app-sdk-ios/blob/1.8.0/documentation/ConnectIQ_iOS_SDK.html)も参照。

## 検証状況と追加確認

ForeAthlete 55では旧版Data FieldへのiPhone送信と、0.6.0へのAndroid送信で、時計側の保存・照合ACKを実機確認した。0.6.0でRunを終了・削除した後、次にRun画面を開いた際の`READY`表示も確認した。最初は「CONNECT IQ」と表示されたが、待つか画面を開き直すと`READY`になり、時計のエラーログに今回のARGUSエラーは記録されていなかった。保存領域の直接照合、0.6.0でのRun中の手動停止と削除ACK、期限動作は未確認。オフライン送信、Run中の停止、次のRunでの非監視は変更前のData Fieldで確認した。`fr55`向けConnect IQビルドと26件のSimulatorテスト、Android・iOSのCIは成功している。

Store版0.1.1の37製品IDでのSDK照合と提出経緯は[0.1.1の提出記録](garmin_store/2026-10-07_experimental_devices.md)を参照。

追加機種は実機未検証のまま試験的な配布対象に含める。通信、表示、警告などの実機確認は順次進め、確認した機種と試験内容を記録する。ビルド成功だけを動作保証とは扱わない。小／大データ欄、MIP／AMOLED、白黒背景、日本語、最大100頂点の保存・再送・ACK、IN／OUT、GPS待ち、有効期限切れ、音・振動を追加確認する。

Forerunner 55実機ではAndroidとiPhoneの双方から送信して保存ACKを確認し、スマホを切断したRun中の判定・音・振動を確認する。追加機種は全IDのシミュレーター結果を記録し、実機試験済みと区別する。PR提出前には `flutter test`、`flutter analyze`、Android全E2E、およびMac上で `bash scripts/run_ios_e2e.sh <simulator-udid>` を実行し、結果をPRに記録する。
