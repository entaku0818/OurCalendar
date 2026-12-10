# 個人向け会話カレンダー・検証用試作

起動: リポジトリ直下で `python3 -m http.server 8765 --bind 127.0.0.1 --directory prototype`。
Chromeで http://127.0.0.1:8765 を開く。

## 試してほしい流れ

1. 「いつか京都に行きたい」を送信し、確認画面で「未確定で保存」。
2. 一覧の「会話で続きを決める」を選び、「明日15時」を送信。
3. 日付・時刻と名前を確認し、「確定して保存」。
4. ページを再読み込みして予定が残ることを確認。
5. 「来週友だちとごはん。日時は未定」も保存し、未確定フィルターで確認。

確認したいこと: 曖昧な予定を残す価値があるか、続きの会話へ戻れるか、保存前の確認が負担にならないか。

## 範囲

- 個人用。追加、未確定保存、既存予定への日時追記、編集、確定、削除。
- localStorageで同じブラウザ・同じオリジンに保存。会話ログは再読み込み時に消えるが、予定と入力メモは残る。
- Google: GISの読み取り専用OAuthとCalendar API。カレンダー一覧の選択、表示月と前後1週間の予定取得、手動更新、接続解除。トークン・外部予定はメモリ内のみで再読込時に破棄。
- Apple/Google: .icsファイルを選んで表示。自動同期ではない。同じ取り込み元の再取り込みは置換。ファイルはサーバーへ送信しない。
- AI、音声入力、通知、Swift/Kotlin実装は含まない。
- ルールによる日本語日時読み取り。「今日・明日・明後日」「M月D日」「YYYY年M月D日」「15時・午後3時半・15:30」対応。
- 「来週」「夕方」「来月」などは自動で日時を埋めない。候補を常に確認画面で修正可能。
- Google接続では公式GISスクリプトとGoogle Calendar APIのみを利用。外部予定をこのアプリの保存データに混ぜない。
- カレンダー主画面は月表示＋選択日の予定。日付のある未確定予定も表示し、日付のない予定は下の一覧に残す。

## Google接続設定

`config.js`のGOOGLE_CLIENT_IDは公開用WebクライアントID（秘密鍵ではない）。画面内の「接続・取り込みについて」でも上書きできる。
Google Cloud側でCalendar API、有効なOAuth同意画面・テストユーザー、および承認済みJavaScript生成元 `http://127.0.0.1:8765` を設定する。未設定時は接続成功しない。アクセストークンやClient Secretを設定ファイルに保存しない。

## Apple取り込み

Macカレンダーで対象カレンダーを選択し「ファイル → 書き出す → 書き出す」で.icsを保存。取り込み元をAppleにしてファイルを選ぶ。最大5MB。ical.js 2.2.1（MPL-2.0）をvendor配下に固定。
繰り返し・除外日・変更例外・VTIMEZONE付きのタイムゾーンに対応。定義のないTZIDは日時を誤表示しないよう取り込みエラーにする。展開上限は5万回。異なるファイルの取り込みは同じ元の予定を置き換える。
ネイティブiOS版の継続連携はEventKitで行う予定で、今回のブラウザ実装には含まない。

会話内プレビューは外部API通信に対応しないため、実Google接続とファイル取り込みはローカルURLで検証する。

## 検証

`node --test prototype/parser.test.mjs` — 日時解釈8件。
`node --input-type=module --check < prototype/app.js` — 構文確認。

2026-12-10: 上記テスト8件と構文確認成功、HTTP 200を確認。Chrome操作ホストが利用できず、画面操作・再読込・狭い画面の実検証は未実施。

## 2026-12-10 外部カレンダー表示追加の検証

`TZ=Asia/Tokyo node --test prototype/*.test.mjs` — 18件成功。DOM検証で未確定保存→会話で日時追加→確定→カレンダー反映・表示切替を確認（frontendの既存jsdom依存を使用）。
JavaScript構文チェック・git diff --check成功。
Google OAuthの実アカウント接続、Appleの実ファイル、Chromeの画面操作は未検証。Google Cloud側の承認済みオリジン設定は未確認。

参照: https://developers.google.com/identity/oauth2/web/guides/use-token-model
https://developers.google.com/workspace/calendar/api/v3/reference/calendarList/list
https://support.apple.com/en-am/guide/calendar/icl1023/mac
https://developer.apple.com/documentation/EventKit/accessing-the-event-store
