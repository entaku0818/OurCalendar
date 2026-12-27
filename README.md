# OurCalendar - みんなのカレンダー

個人カレンダーに登録した予定を、夫婦・家族などの共有カレンダーへ振り分けます。iOS と Android はそれぞれ独立して動作し、React Native、Node.js、専用サーバーは不要です。

## 使い方

1. カレンダーの提供元で、共有相手が閲覧できるカレンダーを用意し、端末に同期します。相手は普段のカレンダーで予定を確認でき、OurCalendar のインストールは不要です。
2. カレンダーの読み書きを許可し、個人用を1つ、書き込み可能な共有先を1つ以上選びます。書き込み権限だけでは共有相手は判別できません。保存前にアカウントと共有メンバーを確認してください。
3. 過去7日から90日先までの予定を共有先ごとに仕分けます。右スワイプで「詳細」「時間のみ」、左スワイプで「非公開」を選べます。ボタンも使えます。確認画面で確定するまで書き込みません。

| 選択 | 共有される内容 |
| --- | --- |
| 詳細 | 件名・場所・日時。メモ、URL、参加者は転記しません |
| 時間のみ | 「予定あり」と日時。場所は空欄です |
| 非公開 | その共有先には登録しません。共有済みなら確認後に対応するコピーを削除します |

繰り返しは各回を単発の予定として扱います。元予定の変更や消失は再確認してから反映します。期間外への移動や同期遅延でも見つからない場合があるので、削除前に元予定を確認してください。共有先の選択を解除してもコピーは残ります。

## 旧版との差分と制約

- フリック仕分け・予定一覧・予定作成編集・複数グループを端末のカレンダー中心に再構成しました。iOS は月の日付選択、日・週表示、期間内検索と標準編集画面、Android は週表示とカレンダーアプリへの導線を備えます。標準編集画面での操作は仕分けの確認対象外です。
- 旧版の直接の Google OAuth、プロフィール、アプリ内グループ作成・招待、API 同期は移植していません。Google などのアカウント同期と共有管理は OS と提供元に任せます。旧アプリ内のデータや仕分け履歴の自動移行はありません。
- 任意の通知は iOS では毎朝9時の定時確認、Android では朝9時を目安に開始する日次の未処理チェックです。OS により実行が遅れる場合があります。通知に予定名は含みません。
- 端末内の対応履歴と共有先の内容を照合し、外部変更・削除や重複候補があるときは操作を止めます。既存予定は開始・終了と件名または「予定あり」で照合し、自動で所有扱いにしません。競合時は標準カレンダーを確認してください。
- 履歴は端末間で同期しません。再インストール、プロバイダーによる ID 変更、複数端末の同時操作、予定保存と履歴保存の間の中断では完全な重複防止は保証できません。反映先の同期は提供元に依存します。

## ネイティブ版のビルドとテスト

iOS 17 以降。収録した Xcode プロジェクトを開きます。構成を変更する場合は ios/ で xcodegen generate を実行します。テストは実カレンダーに接続せずに判定ロジックを検証します。

```bash
cd ios
xcodebuild -project OurCalendar.xcodeproj -scheme OurCalendar -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO build test
```

Android 8.0 以降。JDK 17 と Android SDK 36 を使用します。

```bash
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

## プロジェクト構成

```
OurCalendar/
├── ios/               # SwiftUI + EventKit
├── android/           # Kotlin + Compose + CalendarContract
├── frontend/          # React Native (Expo) アプリ
├── backend/           # Go API サーバー
└── infra/             # GCPインフラ設定
    ├── terraform/     # Terraform設定
    └── scripts/       # デプロイスクリプト
```

## 技術スタック

### 旧版 Frontend
- React Native (Expo SDK 54)
- TypeScript
- React Navigation
- expo-auth-session (Google OAuth)

### Backend
- Go 1.22
- chi router
- PostgreSQL

### Infrastructure
- Google Cloud Platform
  - Cloud Run
  - Cloud SQL (PostgreSQL)
  - Cloud Build
  - Secret Manager

## 旧版とサーバーの開発環境

### 旧版 Frontend

```bash
cd frontend
npm install
npx expo start
```

### Backend

```bash
cd backend
go mod download
go run ./cmd/api
```

### Infrastructure

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# terraform.tfvarsを編集
terraform init
terraform plan
terraform apply
```

## 環境変数

### 旧版 Frontend (.env)
```
EXPO_PUBLIC_GOOGLE_CLIENT_ID=your-google-client-id
EXPO_PUBLIC_GOOGLE_IOS_CLIENT_ID=your-ios-client-id
EXPO_PUBLIC_GOOGLE_ANDROID_CLIENT_ID=your-android-client-id
EXPO_PUBLIC_API_URL=https://your-api-url
```

### Backend
環境変数はCloud Run / Secret Managerで管理

## デプロイ

mainブランチへのpushで自動デプロイ（Cloud Build）

## ライセンス

Private
