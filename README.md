# OurCalendar - みんなのカレンダー

個人カレンダーに登録した予定を、夫婦・家族などの共有カレンダーへ振り分けます。iOS と Android はそれぞれ独立して動作し、ネイティブ版の利用に専用サーバーは不要です。

## 使い方

1. カレンダーの提供元で、共有相手が閲覧できるカレンダーを用意し、端末に同期します。相手は普段のカレンダーで予定を確認でき、OurCalendar のインストールは不要です。
2. カレンダーの読み書きを許可し、個人用を1つ、書き込み可能な共有先を1つ以上選びます。書き込み権限だけでは共有相手は判別できません。保存前にアカウントと共有メンバーを確認してください。
3. 過去7日から90日先までの予定を仕分けます。確認画面で確定するまで書き込みません。

iOS の「共有のおすすめ」は、今日を含む7日間を中心に、出張や日をまたぐ予定は90日先まで確認します。終了した予定や通常の朝会などを除き、繰り返しは直近の1回を候補にします。おすすめの仕分けは1日最大5件で、「その他の予定を見る」から残りの未仕分け予定も検索・共有できます。

同じ個人用カレンダー・共有先・件名での選択を端末内で次の提案に使います。対応端末で利用可能な場合、Apple の Foundation Models の端末内モデルに判断の難しい予定の件名（最大80文字）と曜日・時間帯を渡します。1回の更新で最大8件を判定し、利用できない場合や失敗時もルールによる提案を続けます。判定は共有操作を行いません。

iOS はおすすめを1枚ずつ表示します。右にフリックで「共有する」、左で「共有しない」、下のボタンで「時間だけ共有する」を選べます。フリックすると仮仕分けして次の予定に進み、最後にまとめて確認します。途中で「1件戻す」や「○件を確認」も使えます。確定前に共有先ごとの変更や予定の取り消しができます。仮仕分けはメモリ上だけに保持し、アプリ終了時に破棄します。変更・削除、重複候補、仕分け済みの予定は「変更と履歴」で確認します。

Android は共有先ごとにカードを表示します。右フリックで「詳細」「時間のみ」、左フリックで「非公開」を選べます。

| 選択 | 共有される内容 |
| --- | --- |
| 詳細 | 件名・場所・日時。メモ、URL、参加者は転記しません |
| 時間のみ | 「予定あり」と日時。場所は空欄です |
| 非公開 | その共有先には登録しません。共有済みなら確認後に対応するコピーを削除します |

繰り返しは各回を単発の予定として扱います。元予定の変更や消失は再確認してから反映します。期間外への移動や同期遅延でも見つからない場合があるので、削除前に元予定を確認してください。共有先の選択を解除してもコピーは残ります。

## 旧版との差分と制約

- フリック仕分け・予定一覧・予定作成編集・複数グループを端末のカレンダー中心に再構成しました。iOS の「カレンダー」は週表示のみです。左右スワイプや矢印で週を移動し、横に7日、縦に24時間を表示します。日付や予定をタップするとその日の詳細を確認できます。週内検索と標準編集画面が使えます。Android は週表示とカレンダーアプリへの導線を備えます。標準編集画面での操作は仕分けの確認対象外です。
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
├── prototype/         # ブラウザ用の試作品と独立したテスト
├── backend/           # Go API サーバー
└── infra/             # GCPインフラ設定
    ├── terraform/     # Terraform設定
    └── scripts/       # デプロイスクリプト
```

## 技術スタック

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

## 試作品のテスト

Node.js 22 で実行します。依存関係は試作品の DOM テスト専用です。

```bash
cd prototype
npm ci
npm test
```

## サーバーの開発環境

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

### Backend
環境変数はCloud Run / Secret Managerで管理

## デプロイ

mainブランチへのpushで自動デプロイ（Cloud Build）

## ライセンス

Private

## iOS プレミアム

週カレンダー、手動仕分け、共有先1つ、1日5件までのおすすめは無料です。受け取る家族は購入不要です。プレミアムではおすすめの件数制限が外れます。候補の対象期間・繰り返しの絞り込み・端末内モデルの利用条件は変わりません。

| 商品 ID | 種類 | 日本での設定案 |
| --- | --- | --- |
| com.entaku.ourcalendar.premium.monthly | 自動更新・1か月 | 500円 |
| com.entaku.ourcalendar.premium.yearly | 自動更新・1年 | 3,600円、対象者は最初の1週間無料 |
| com.entaku.ourcalendar.premium.lifetime | 非消費型 | 7,800円 |

- 月額と年額は同一グループ・同一レベル。買い切りは別商品です。プレミアム利用中は新しい購入ボタンを隠します。設定で購入を復元・管理できます。
- 共有先を複数選ぶ場合はプレミアムが必要です。期限切れ後は自動で共有先を選びません。共有先を1つに絞って保存すると無料で仕分けを続けられます。過去のコピーはそのまま残ります。
- 設定で保存した件名ルールは個人用と共有先の組み合わせに限定し、上から最初に一致したものを使います。「ルールでまとめて仮仕分け」で適用します。繰り返しの一括操作は選んだ回から読み込み期間内の未仕分け分までです。どちらも最終確認後に書き込みます。
- 条件付き通知は最後の更新時に未仕分けがあれば次の朝9時に1回予約します。バックグラウンドで予定を監視し続ける機能はありません。

### 開発と販売設定

Xcode の OurCalendarLocal スキームで StoreKit/Premium.storekit を使ってローカル購入を試せます。通常の OurCalendar スキームはローカル商品設定を読みません。設定ファイルはテスト用で、App Store Connect への登録や販売開始は行いません。

販売前に com.entaku.ourcalendar のアプリ登録、上記3商品の価格・説明・無料体験、契約、公開用プライバシーポリシーとストア情報を確認し、Sandboxで新規購入・復元・期限切れ・返金を検証してください。表示価格と無料体験の対象可否は StoreKit の応答を使用します。

通常スキームでは商品定義と無料枠のテストを実行します。StoreKit のテスト取引・権限再取得・返金は OurCalendarLocal スキームのテストで確認します。

### RevenueCat

通常の iOS アプリは RevenueCat の [OurCalendar](https://app.revenuecat.com/projects/725d661d/overview)（proj725d661d、App Store アプリ appdfe3fa1b47）を使用します。現在の Offering は `default`、利用権は `premium` です。年額・月額・買い切りの Package は順に `$rc_annual`、`$rc_monthly`、`$rc_lifetime` です。購入画面はアプリ内の SwiftUI で表示し、価格と無料体験の対象は各 Package の StoreKit 商品から取得します。

通常版は RevenueCat の匿名 ID で購入・復元し、CustomerInfo の有効な premium 権限を確認します。カレンダーや予定の内容を課金 SDK に渡しません。OurCalendarLocal の Debug 実行とテストでは RevenueCat への送信を止めて StoreKit のローカル設定を使います。テスト取引の成功と RevenueCat 経由の購入検証は別々に確認してください。

App Store Connect 側で3商品を登録したら、RevenueCat の Apple 購入検証用キーの設定と商品の対応を確認します。特に買い切りは非消費型として設定し、Sandbox で継続利用・復元・返金を確認します。アプリに含めるのは公開 SDK キーのみです。
