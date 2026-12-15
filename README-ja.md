# WEFT

<p align="center">
  <a href="./README.md">English</a> | <strong>日本語</strong>
</p>

WEFTは、スレッド管理、Botメッセージの共同編集、予約・定期投稿を行うセルフホスト型Discord Botです。

## 主な機能

### スレッド管理

スレッドを手動でクローズするほか、一定期間投稿のないスレッドを自動的にクローズする設定ができます。指定時間後のクローズ予約や、スレッド名・作成者などで候補を絞り込み、選択したスレッドをまとめてクローズする操作も行えます。

### Botメッセージの共同編集

Bot名義で投稿したメッセージを、権限を持つ複数の管理者が共同で編集できます。

### メッセージの予約・定期投稿

指定した日時や一定時間後にメッセージを投稿するよう予約できます。毎日・毎週の定期投稿も設定でき、投稿内容や予定の変更、予約の取り消しができます。

### メッセージリンクのプレビュー

同じサーバー内のメッセージリンクから、リンク先の内容をプレビューします。公開可能と確認された内容は自動表示し、それ以外は閲覧権限を確認したユーザーにのみ表示します。

### 権限確認と監査ログ

管理操作では実行者とBotの権限を確認し、操作結果や設定変更の履歴を記録します。監査イベントは、指定したDiscordチャンネルへの通知も設定できます。

## ドキュメント

機能の使い方、コマンド、設定、更新、バックアップ・復旧については、[公式Wiki](https://github.com/cludewn/WEFT/wiki/Home-ja)を参照してください。

## 導入

LinuxホストにDocker Engine 28.0.0以降、Docker Compose 2.24.4以降、Bash 4.4以降を用意し、WEFTを1台稼働させます。

同梱のComposeファイルはPostgreSQLを`127.0.0.1`にバインドします。旧バージョンのDocker Engineでは、同じL2ネットワーク上の別ホストから公開ポートに到達できる場合があります。旧バージョンを使う場合は、導入前に信頼できないホストからネットワークを隔離し、到達できないことを確認してください。[Dockerのポート公開ドキュメント](https://docs.docker.com/engine/network/port-publishing/#publishing-ports)を参照してください。

公開イメージは現在 `linux/amd64` 向けです。ARM64 などでは[ソースビルド手順](docs/development.md#source-builds-with-compose)を参照してください。

1. [Discordアプリを作成して導入](https://github.com/cludewn/WEFT/wiki/Installation-and-Setup-ja#create-and-install-the-discord-application)します。
2. 専用ディレクトリに、同じリリースの`compose.yaml`、`.env.example`、`deploy.sh`を取得します。以下はv0.1.0用です。リリースのファイルと対応する公開GHCRイメージが利用可能になってから実行してください。
3. 非公開の`.env`を用意し、PostgreSQLのパスワード、DiscordボットのトークンとApplication IDを設定し、DB名とロールを確認します。

```sh
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/compose.yaml
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/.env.example
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/deploy.sh
(umask 077; cp -n .env.example .env)
chmod 600 .env
```

`.env`は非公開のエディターで編集します。コピー操作で既存ファイルは上書きされません。設定後に実行します。

```sh
bash deploy.sh setup
docker compose ps
```

既定でGlobalコマンドを登録します。一時的に失敗した場合は原因を解消し、同じコマンドで再試行します。稼働準備完了が表示されたら、権限のある管理者として`/config show`を試してください。通常のメンテナンスではPostgreSQLを稼働させたまま、`docker compose stop -t 45 app`で停止し、`docker compose start app`で再開します。

更新時は既存のディレクトリ、`.env`、自動生成された`compose.override.yaml`を維持し、更新先のリリースの3ファイルとリリースノートを確認します。新しい既定イメージを使う場合は、非公開設定から古い`WEFT_IMAGE`の指定を外し、デプロイを実行するシェルで`unset WEFT_IMAGE`を実行します。明示指定する場合は目的のタグまたはDigestを選び、シェルの設定で上書きされないことを確認します。Global登録を使用している場合は`bash deploy.sh update --global`を実行します。Guild登録、ソースビルド環境の移行、失敗時の復旧は[運用ガイド](https://github.com/cludewn/WEFT/wiki/Operations-ja#upgrade-in-order)を参照してください。

## セキュリティ

脆弱性は[SECURITY.md](SECURITY.md)に従って非公開で報告してください。公開Issueには脆弱性の詳細を投稿しないでください。

## ライセンス

WEFTは[MIT License](LICENSE)で配布しています。[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)は、配布物に含まれる依存パッケージのライセンス資料を補足します。
