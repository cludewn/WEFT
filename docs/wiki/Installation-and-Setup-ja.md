# インストールと初期設定

[ホーム](Home-ja) · [コマンド一覧](Command-Reference-ja) · [トラブルシューティング](Troubleshooting-ja) · [English](Installation-and-Setup)

Discordアプリの準備からWEFTの起動までを説明します。セルフホストには、ホスト、非公開設定、PostgreSQLデータ、バックアップの保守が必要です。

公開イメージは現在 `linux/amd64` 向けです。ARM64 などでは[ソースビルド手順](https://github.com/cludewn/WEFT/blob/main/docs/development.md#source-builds-with-compose)を参照してください。

<a id="prerequisites"></a>

## 稼働環境を用意する

Linux上でBash 4.4以降、Docker Compose 2.24.4以降、Docker Engine 28.3.3以降を使用します。利用環境に該当するセキュリティ修正が適用されたEngineを選んでください。スクリプトはutil-linuxの`flock`、GNU coreutilsの`cat`、`chmod`、`date`、`dirname`、`mkdir`、`mktemp`、`mv`、`rm`、`sha256sum`、`sleep`と、`grep`、`sed`を使用します。取得例には`curl`が必要です。導入先のローカルLinuxホストを指すDockerコンテキストを使ってください。

同時に稼働するWEFTは1台です。1台で複数のDiscordサーバーに対応し、設定はサーバーごとに保存します。

<a id="verify-network-isolation"></a>

### 最低バージョンを満たさないEngineでネットワーク隔離を検証する

同梱のComposeファイルはPostgreSQLを`127.0.0.1`にバインドします。Docker Engine 28.0.0未満では、同じL2ネットワーク上の別ホストからlocalhostに公開したポートに到達できる場合があります。[Dockerのポート公開ドキュメント](https://docs.docker.com/engine/network/port-publishing/#publishing-ports)

これとは別に、28.2.0から28.3.2には、`firewalld`の再読み込み後にDockerブリッジへの経路を持つ別ホストからループバックに公開したポートに到達できる脆弱性があります。この脆弱性は28.3.3で修正されています。[Mobyのセキュリティアドバイザリ](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4)

最低バージョンを満たさないEngineを使う場合は、信頼できないネットワークから導入先を隔離してください。導入前に、使い捨てのテスト環境で隔離を検証します。

1. 導入先と同じDockerネットワーク構成、ルーティング、ファイアウォール条件を再現します。コンテナのポート`5432`でテスト応答を返す一時TCPリスナーを起動し、導入先と同じループバックアドレスとホスト側ポートにマッピングします。テストデータだけを使い、実際のPostgreSQLや認証情報は使用しません。
2. Dockerホストから`127.0.0.1`のホスト側公開ポートに接続し、リスナーからテスト応答を受け取れることを確認します。リモート側の確認中もリスナーを起動したままにします。
3. 信頼できないネットワークを代表する別ホストから、次の接続先を個別に確認します。該当する場合は、Dockerホストと同一L2セグメント上のホストからも確認します。
   - そのネットワーク上のDockerホストのアドレスとホスト側公開ポート。
   - Dockerブリッジへの該当する各直接ルーティング経路を通じた、テストコンテナのIPアドレスとコンテナ側ポート`5432`。

   該当する経路がすべて検証に含まれ、テストホスト側のルーティングが導入先のネットワーク構成と一致していることを確認します。該当するリモート接続はすべて失敗する必要があります。リスナーの停止、検証経路の不足、テストホスト側のルーティング不備がある場合は、隔離を確認できません。

   Docker Engine 28.0.0未満では、導入先のネットワーク構成から、Dockerホストと信頼できないホストが同じL2セグメントに属していないことを別途確認します。L2分離を確認できない場合は、導入前に[稼働環境の要件](#prerequisites)を満たすセキュリティ修正済みのDocker Engineへ更新してください。

4. `firewalld`を使用している場合はその再読み込みを含め、該当するファイアウォールの再読み込み後にローカルのテスト応答を再確認し、該当するリモート経路ごとに隔離の確認を繰り返します。隔離を確認できない場合は、導入前に[稼働環境の要件](#prerequisites)を満たすセキュリティ修正済みのDocker Engineへ更新してください。
5. 検証後は、一時リスナー、テストコンテナ、一時ネットワークリソースを削除します。結果が当てはまるのは検証時の条件です。Engine、ネットワーク、ファイアウォールの設定が変わった場合は再検証してください。

<a id="create-and-install-the-discord-application"></a>

## Discordアプリを作成して導入する

1. [Discord Developer Portal](https://discord.com/developers/applications)でアプリを作成します。
   Application IDを控え、Bot設定からトークンを取得して非公開で保管します。
2. **Guild Install**だけを設定します。User InstallとDMには対応しません。
   Discord Provided Linkで`bot`と`applications.commands`のスコープを選びます。
3. WEFTの機能を使用するため、**チャンネルを見る**、**スレッドの管理**、**メッセージを送信**、
   **スレッドでメッセージを送信**、**メッセージ履歴を読む**、**埋め込みリンク**の権限を選びます。Administratorは付与しません。
4. リンク検出のため、Bot → Privileged Gateway Intentsの**Message Content Intent**を有効にします。
   Server MembersとPresenceは不要です。プレビューをオフにしても、実行時のIntent設定は動的には除去されません。
5. 対象サーバーへ導入し、チャンネルの権限上書きを確認します。導入時の権限だけでは各チャンネルでの有効な権限は決まりません。現在のロールとチャンネルの権限上書きも確認してください。
   非公開スレッドは実際のアクセスが必要です。WEFTが送信のために自動参加することはありません。

| コマンドの種類       | 実行者に必要な権限 |
| -------------------- | ------------------ |
| `/config`            | サーバーの管理     |
| `/thread`            | スレッドの管理     |
| `/message`と予約投稿 | メッセージの管理   |

コマンドの表示だけでは許可になりません。WEFT自身の権限は別に確認し、Administratorを使わず必要なチャンネル権限を付与してください。

<a id="prepare-the-checkout-and-configuration"></a>

## リリースのファイルを取得し、非公開設定を準備する

専用ディレクトリを作り、そこで以下を実行します。例はv0.1.0用です。タグのファイルと`ghcr.io/cludewn/weft:v0.1.0`の両方が利用可能になってから実行してください。イメージが未公開の場合、セットアップは取得の段階で止まります。ソースからビルドする場合は[開発ドキュメント](https://github.com/cludewn/WEFT/blob/main/docs/development.md#source-builds-with-compose)を参照してください。

```sh
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/compose.yaml
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/.env.example
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/deploy.sh
(umask 077; cp -n .env.example .env)
chmod 600 .env
```

既存の`.env`は維持してください。強い`DATABASE_PASSWORD`、非公開の`DISCORD_TOKEN`、Discordの`DISCORD_APPLICATION_ID`を設定し、テンプレートの`DATABASE_NAME`と`DATABASE_USER`を確認します。詳細は[設定リファレンス](#configuration-reference)を参照してください。

<a id="build-migrate-deploy-commands-and-start"></a>
<a id="build-and-migrate"></a>
<a id="start-application"></a>

## 一括セットアップを実行する

```sh
bash deploy.sh setup
docker compose ps
```

セットアップはイメージの明示的な取得、PostgreSQLの起動確認、マイグレーション、コマンド登録、アプリ起動、readiness確認を行います。一時的に失敗した場合は原因を解消し、同じセットアップコマンドを再実行します。未完了セットアップの記録と一致しない既存プロジェクトやボリュームには[更新または復旧の手順](Operations-ja#upgrade-in-order)を使います。

<a id="register-commands"></a>

## コマンド登録の範囲を選ぶ

既定はGlobal登録なので、サーバーIDの設定は不要です。指定したサーバーだけに登録する場合は、サーバーIDを明示します。

```sh
bash deploy.sh setup --guild 123456789012345678
```

複数のサーバーに登録する場合は`--guild ID`を繰り返します。Globalにも登録する場合は`--global`を加えます。登録は選んだ範囲の定義だけを置き換えます。同名コマンドが重複する場合は両方の範囲を確認してください。登録範囲は利用者が使えるコマンドを制御します。Botは導入済みで権限を持つサーバーで稼働します。

セットアップと別に登録する場合は、検証済みの対象イメージを指定して`docker compose run --rm --no-deps app node dist/deploy-commands.js --global`を実行します。Guild登録では非公開設定に`DISCORD_GUILD_ID`を指定し、`--global`を省きます。通常起動ではコマンド定義を変更しません。

<a id="verify-the-first-run"></a>

## 初回の動作を確認する

コンテナ内で稼働準備状態を確認します。

```sh
docker compose exec -T app node -e "fetch('http://127.0.0.1:' + process.env.HEALTH_PORT + '/health/ready').then(r => process.exit(r.status === 200 ? 0 : 1)).catch(() => process.exit(1))"
```

終了コード0は、その確認時点でHTTP 200が返されたことを示します。[アプリのログ取得方法](Operations-ja#inspect-operation-logs)に従い、`application_ready`も確認してください。
非公開のIDや内容を含む生ログは公開しないでください。
管理者として[`/config audit-log show`](Commands-Config-ja#config-audit-log-show)、
[`/config show`](Commands-Config-ja#config-show)を実行します。監査通知先は初期状態では無効です。
ポリシーを有効にする前に[設定](Configuration-ja)へ進み、確認用に作成したスレッドや投稿で、実行者だけへの応答と権限を確認します。
readinessは確認時点の稼働状態を示します。将来のAPI操作の成功や、復旧後の整合性を保証するものではありません。
失敗時は[トラブルシューティング](Troubleshooting-ja)を参照してください。

| 確認項目                | 確認する結果                                                                      |
| ----------------------- | --------------------------------------------------------------------------------- |
| コンテナの稼働準備状態  | 確認コマンドが終了コード0を返します。その時点でHTTP 200が返されたことを示します。 |
| 起動ログ                | `application_ready`                                                               |
| Discordの登録・アクセス | 権限を持つ管理者が`/config show`を実行すると、本人だけに応答が表示されます。      |
| 初期の監査通知先        | 未設定なら`/config audit-log show`で無効と表示します。                            |

次は[サーバー設定](Configuration-ja)へ進み、[確認用スレッドのクローズ](Thread-Lifecycle-ja)または[管理メッセージの送信](Managed-Messages-ja)を試します。readinessだけでは、これらの操作の成功は確認できません。

<a id="configuration-reference"></a>

## ホスト・コンテナの設定リファレンス

Docker Composeはチェックアウトの`.env`を変数の展開に使い、`compose.yaml`に定義された変数を各コンテナへ渡します。
ホストのシェルですでにエクスポートされた変数がある場合は、その値が`.env`より優先されます。秘密情報を出力せず、設定の競合がないことを確認してください。
ホストのNode.js・pnpmコマンドは`.env`を**自動では読み込みません**。開発ツールを使う場合は環境管理ツールまたはNode.jsの`--env-file`オプションで読み込みます。
ComposeとNode.jsで共用する設定には、値を直接記述してください。Node.jsはCompose形式の`${...}`を展開しません。
特殊文字を含む値は、[Composeのファイル構文](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/#env-file-syntax)と
[Node.jsのファイル構文](https://nodejs.org/download/release/v24.11.0/docs/api/cli.html#--env-filefile)に従って引用符で囲みます。

| 設定                                                                          | 設定する値・使用条件                                                                       |
| ----------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| WEFT_IMAGE                                                                    | 任意のイメージ上書き。バージョンタグまたはSHA-256のリポジトリダイジェストを指定できます。  |
| DATABASE_HOST、DATABASE_PORT、DATABASE_NAME、DATABASE_USER、DATABASE_PASSWORD | 必須です。ホストからは、対象DBのアドレスと1～65535のポートを指定します。                   |
| DATABASE_SSL                                                                  | 任意です。既定値はfalseで、trueでは証明書検証付きTLSが必要です。                           |
| DISCORD_TOKEN、DISCORD_APPLICATION_ID                                         | 実行時に必須です。後者にはBot User IDではなくApplication IDを指定します。                  |
| DISCORD_GUILD_ID                                                              | 手動でGuild登録する場合に使用します。`deploy.sh`では`--guild ID`でサーバーIDを指定します。 |
| LOG_LEVEL                                                                     | 任意です。既定値はinfoです。                                                               |
| HEALTH_PORT                                                                   | 任意です。既定値は3000で、コンテナ内のヘルス監視用HTTPサーバーのポートを指定します。       |

`DATABASE_SSL`、`LOG_LEVEL`、`HEALTH_PORT`は、`.env`でコメントアウトしたままで上記の既定値を使用できます。
通常運用では`TEST_DATABASE_*`は不要です。PostgreSQL統合テストでは、`TEST_DATABASE_HOST`、`TEST_DATABASE_PORT`、
`TEST_DATABASE_NAME`、`TEST_DATABASE_USER`、`TEST_DATABASE_PASSWORD`、`TEST_DATABASE_SSL`の6項目すべてを明示的に設定します。
`TEST_DATABASE_SSL`を含め、どの項目にも既定値はありません。専用のテストDBを使用し、本番DBは使用しないでください。

Composeは`.env`内の値にかかわらず、アプリコンテナの`DATABASE_HOST`を`postgres`、`DATABASE_PORT`を`5432`に設定します。
ホストからDBへ接続するコマンドでは、`127.0.0.1`と`DATABASE_PORT`で指定したホスト側のポート（既定5432）を使います。
WEFT自体をホストで直接実行する場合は、表にある実行時の必須変数をすべて渡してください。Composeによる上書きは適用されません。
ComposeはPostgreSQLの公開ポートをホストの`127.0.0.1`にバインドします。最低バージョンを満たさないDocker Engineを使う場合は、[ネットワーク隔離の検証手順](#verify-network-isolation)を参照してください。データは`postgres-data`の名前付きボリュームに保存します。
アプリのヘルスポートはホストへ公開しません。DBロールには、そのDB内でスケジューラの内部スキーマを作成できる権限も必要です。
