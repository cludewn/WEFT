# 更新と運用

[ホーム](Home-ja) · [コマンド一覧](Command-Reference-ja) · [トラブルシューティング](Troubleshooting-ja) · [English](Operations)

導入済みのWEFTを保守するホスト運用者向けの手順です。アプリは同時に1台だけ稼働させます。正常停止・マイグレーション中もPostgreSQLを起動しておいてください。

日常の確認には次の手順を使い、保守の前には[正常停止を確認](#stop-and-verify)してください。更新する場合は[更新手順](#upgrade-in-order)へ進みます。再起動後は、readinessに加えて[遅延処理も確認](#restart-and-delayed-work)します。

<a id="observe-health-and-logs"></a>

## 通常の稼働を確認する

1. 対象のComposeチェックアウトで`docker compose ps`を実行し、コンテナ状態を確認します。
2. [コンテナ内のreadiness確認](Installation-and-Setup-ja#verify-the-first-run)を実行します。
3. [アプリのログの確認方法](#inspect-operation-logs)に従い、非公開ログで起動・実行結果・停止のイベントを調べます。
4. 更新・再起動後は、見当たらない処理を代替作成する前に[遅延処理の確認](#restart-and-delayed-work)へ進みます。

| 確認先・応答状態    | HTTPステータス・応答            | 確認できること                                                                                         |
| ------------------- | ------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `GET /health/live`  | 200、`{"status":"alive"}`       | ローカルのヘルス監視用HTTPサーバーが応答しています。依存先は調べません。                               |
| `GET /health/ready` | 200、`{"status":"ready"}`       | 起動が`READY`に達し、Discordクライアントが利用可能な状態で、読取専用DBクエリが成功したことを示します。 |
| readinessが不成立   | 503、`{"status":"unavailable"}` | いずれかの条件を確認できていません。下記のアプリログで調べます。                                       |

readinessだけでは予約の実行やDiscordと保存状態の一致は確認できません。不成立の場合は、[起動・readinessの調査](Troubleshooting-ja#startup-migration-or-readiness-failure)へ進んでください。ログは非公開とし、設定、トークン、接続文字列、本文、未加工のエラーを公開しないでください。確認の範囲や間隔は[ヘルス監視の制限](#health-check-limits)で説明します。

<a id="inspect-operation-logs"></a>

## アプリのログで処理を調べる

ホスト運用者は、アプリコンテナが出力するJSON形式のログを読めます。対象のComposeプロジェクトから、次の読取専用コマンドを実行します。`30m`は、最初の操作と再起動があればその時刻も含む期間へ調整してください。

```sh
docker compose logs --since 30m --no-color app
```

ここでも導入環境のプロジェクト名・設定ファイル・Composeファイルの指定を使用します。`event`欄を読み、操作日時と、記録されていれば`guildId`（サーバーID）、`threadId`（スレッドID）、`scheduledActionId`（予約ID）、`occurrenceId`（定期投稿の実行回ID）を保存した応答と照合します。すべてのイベントに全IDがあるわけではありません。これはWEFTの処理を調べるログであり、[DBの監査履歴](Audit-and-Privacy-ja#audit-storage-reference)やDiscord通知とは別です。

- **起動・停止:** `application_ready`は起動完了、`startup_step_failed`の`startupStep`は失敗した起動段階です。停止は`shutdown_completed`・`shutdown_timed_out`も照合します。

- **結果不明のクローズ・状態反映:** `thread_lifecycle_failed`・`thread_lifecycle_outcome_unknown`の対象ID、操作、`failureCode`を確認します。`thread_lifecycle_reconciliation_`で始まるイベントは、結果確認のためDiscordを再取得する処理です。警告では対象取得不能・読取拒否・再確認の予定などを調べられますが、元の変更が拒否された証明ではありません。

- **自動クローズ:** `automatic_close_candidate_execution_failed`の対象ID、`outcome`（結果）、`failureCode`を確認します。`automatic_close_sweep_scan_failed`は候補ページの取得失敗です。`automatic_close_sweep_completed`は集計で、候補0件なら出力しません。

- **予約クローズの実行:** `scheduled_thread_close_execution_finished`の`scheduledActionId`、`outcome`、該当時の`reason`・`failureCode`を、実際のスレッドと予約に照合します。

- **保存したクローズ予約の実行準備:** `scheduled_thread_close_startup_recovery_completed`・`scheduled_thread_close_runtime_reconciliation_completed`は、起動時・定期確認で保存予約から実行指示を再登録する処理の集計です。末尾が`_failed`なら確認処理の失敗を調べます。集計の完了は、個別スレッドのクローズ完了ではありません。

- **予約投稿・定期投稿:** `scheduled_message_execution_finished`の予約IDと結果、`recurring_execution_finished`の実行回IDと結果を確認します。`recurring_execution_unconfirmed`は結果を確定できなかった状態です。代替投稿の前にlist・statusと実際の投稿先も照合します。

- **監査通知の不達:** `audit_notification_delivery`の`source`（監査の種類）、`auditId`、`outcome`と、記録があれば送信先・サーバーIDを確認します。元の管理操作の失敗を示すイベントではありません。

既定の`LOG_LEVEL=info`では、`thread_lifecycle_pending`や個別処理段階など、debug専用の詳細は出力しません。設定したレベルによってはさらに記録が減り、古いコンテナのログを取得できない場合もあります。該当行がないことは成功・失敗・処理なしの証明ではありません。結果不明の変更を再現する目的で再起動やログ設定変更を行わないでください。応答・現在のDiscord状態・取得できたログでも解決しない場合は、その情報を保存し、DBを調査できる運用者が該当する保存記録を調べます。全スレッド操作の進捗表示や監査履歴検索を行うスラッシュコマンドはありません。

ログは非公開で保管します。共有するのは必要なイベント欄を安全に伏せたものだけとし、認証情報・本文・設定全体を公開しないでください。

<a id="stop-and-verify"></a>

## アプリを停止して正常終了を確認する

意図したComposeプロジェクトから実行します。

```sh
stop_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
docker compose stop -t 45 app
docker compose ps -a app
docker compose ps postgres
docker compose logs --since "$stop_started_at" --no-color app
```

アプリが終了コード0で停止し、この停止に対応したshutdown_completedがあり、PostgreSQLが動き続けていることを確認します。
docker compose stopの成功だけで正常終了とは判断できません。WEFTは全体で30秒の終了期限、コンテナは45秒の猶予を持ちます。
期限超過や終了処理の失敗では0以外の終了コードを返します。その結果だけで実行中の処理が成功したとは判断できません。停止未確認・失敗はバックアップ・復元・更新の前に調査してください。

<a id="upgrade-in-order"></a>

## 順序に従って更新する

更新先のリリースノートを確認し、使用中のDiscord登録範囲をすべて確認します。元の導入ディレクトリ、非公開設定、Composeプロジェクト名、PostgreSQLボリュームを維持します。[リリースファイル取得手順](Installation-and-Setup-ja#prepare-the-checkout-and-configuration)のタグを更新先に替え、同じディレクトリの`compose.yaml`、`.env.example`、`deploy.sh`を更新します。既存の`.env`は維持してください。独自のプロジェクト名や設定ファイルを使う場合は、毎回同じ`--project-name NAME`と`--env-file FILE`を指定します。

更新前にシェルと非公開設定ファイルの`WEFT_IMAGE`を確認します。新しいリリースの既定値を使う場合は、設定ファイルから古い指定を外し、デプロイと同じシェルで`unset WEFT_IMAGE`を実行します。明示指定する場合は目的のタグまたはDigestを指定します。シェルでエクスポートした値は設定ファイルより優先されるので、ファイルで選択する場合はシェル側の指定を解除します。他の非公開設定と生成済みの`compose.override.yaml`を保持してください。

```sh
bash deploy.sh update --global
```

Guild登録を利用するサーバーごとに`--guild ID`を指定し、Globalも使用している場合は`--global`を加えます。両範囲は独立しており、スクリプトで既存の登録範囲は推定できません。どの使用中の範囲にもコマンド変更が不要と確認できた場合だけ`--skip-registration`を指定します。

スクリプトは旧アプリの停止前にイメージを準備・固定します。Composeプロジェクト、作業ディレクトリ、PostgreSQL 18のクラスタ・DB・ロール・ボリューム、設定上のDiscord Application ID、適用済みのWEFTマイグレーションを照合します。PostgreSQLが稼働する状態で、旧コンテナの終了コード0と今回の`shutdown_completed`を確認します。停止後、非公開の`weft-backups/`に完全なカスタム形式アーカイブ、目次、取得元と更新先の情報を保存します。対象スキーマを確認し、アーカイブ全体を読み取れた場合にバックアップを確定します。確定済みバックアップは保護された保管先へコピーし、[隔離環境で復元を訓練](Backup-and-Recovery-ja#private-storage-and-restore-drills)してください。

固定したイメージでマイグレーションとすべての登録が完了してからアプリを起動します。その後、[readinessと遅延処理を確認](#restart-and-delayed-work)します。通常起動とWEFTのマイグレーション・コマンド登録は分離されています。pg-bossのスキーマはスケジューラーが管理します。

通常のメンテナンスではPostgreSQLを稼働させたまま`docker compose stop -t 45 app`で停止し、`docker compose start app`で準備済みのコンテナを再開します。Composeでも同じプロジェクト・設定ファイル指定を使ってください。成功時に自動生成される`compose.override.yaml`は検証済みのイメージを固定します。リリースファイルの交換時も残してください。通常のファイル自動選択で読み込まれます。`-f`を明示する場合は`-f compose.yaml -f compose.override.yaml`と指定します。設定を変更せず`docker compose up -d`を実行しても、このオーバーライドを読み込めば同じイメージとコンテナを使用します。更新の代わりに`up`、`pull`、アプリの再作成を行わないでください。`unless-stopped`では意図的に停止したアプリはデーモン再起動後も停止状態を維持し、異常終了時は再起動し得ます。Dockerによる再起動はComposeのPostgreSQLヘルス条件を待ちません。WEFTは起動時に依存先を確認します。起動直後の失敗時は原因調査と手動起動が必要になる場合があります。ヘルス状態の悪化だけではDockerは再起動しません。

<a id="migrate-an-existing-source-build"></a>

## ソースビルド環境をリリースイメージへ移行する

**元のComposeプロジェクトのディレクトリ**で作業します。既存のアプリとPostgreSQL、Composeプロジェクト名とボリューム、導入記録にあるイメージ・ソースリビジョンを確認します。PostgreSQL設定と非公開ファイルを保持し、更新先のファイルを同じ場所に置きます。元のプロジェクト名が既定と異なる場合は明示指定します。元のプロジェクトやディレクトリを特定できなければ、先に照合してください。ディレクトリの変更で空のプロジェクトを選ぶ可能性があります。

開発版v0.9.0（リビジョン`4fb0391b34318c1a43a8a3344c9245de6828b6c5`）では、元のプロジェクトで**稼働中の完全なイメージID**を使います。導入記録のIDと照合し、そのリビジョンからビルドしたことを確認します。必要なら元のプロジェクト・ファイル指定を付けて次を実行します。

```sh
docker inspect --format '{{.Image}}' "$(docker compose ps -q app)"
bash deploy.sh update --global --from-v0.9.0 'sha256:REPLACE_WITH_RECORDED_ID'
```

例のIDを置き換え、使用中の登録範囲を指定します。例外はv0.9.0からv0.1.0への移行に限ります。両イメージのコンパイル済み実行ファイル、依存関係の宣言、マイグレーションファイルと、DBの適用済み履歴の一致が必要です。旧ソースリビジョンとv0.1.0実装の基点は依存関係のロックファイルも含めて照合済みです。ラベルがないイメージの出自はスクリプトで証明できません。独自ビルドや出自不明で成果物の異なるものは別途互換性を確認します。他のダウングレードは非対応です。

<a id="recover-a-failed-deployment"></a>

## セットアップや更新の失敗から復旧する

一時的な原因を解消したら、同じディレクトリ・リリース・対象・登録範囲で、同じ `setup` または `update` コマンドを再実行します。非公開の `.weft-deploy.pending`、生成済みの `compose.override.yaml`、バックアップを保持してください。途中でタグが付け替わっても、記録済みのイメージを使います。接続や認証の設定は修正できます。対象 DB と設定上の Application ID は照合されます。

`compose.override.yml`、`docker-compose.override.yml`、`docker-compose.override.yaml` は Compose の自動選択の候補です。存在するとデプロイはイメージ取得や停止前に拒否します。既存ファイルの内容を確認し、利用者自身で保管先や設定を整理してください。生成済みの `compose.override.yaml` はそのまま使えます。

- 更新では、旧アプリの停止証跡、バックアップの取得元・チェックサム、DB と移行履歴を再確認します。更新前のアーカイブを再利用し、対象の移行履歴がすでに揃っていればマイグレーションを再実行しません。登録の途中で止まった場合は、指定済みの全範囲に同じ定義を登録し直します。
- 停止証跡が取れない、確定済みバックアップが欠落・破損した、対象が変わった、移行履歴が不明、またはアプリが稼働中で安全な再開を確認できない場合は停止します。`docker compose ps -a` と記録された失敗段階を確認し、アプリを手動で起動せず、[バックアップと復旧](Backup-and-Recovery-ja)に沿って DB と外部 Discord 操作の状態を調べます。`.partial.` のアーカイブは未確定です。更新後の DB を更新前のバックアップに使わないでください。必要な場合は確認済みの対応する DB とアプリ版を復元します。
- 同じコマンドでの再試行も、アプリの作成と起動を分離し、readiness 確認までは再起動を無効にします。中断時に対象アプリが稼働中なら、そのプロセスと DB の状態を確認してから扱いを決めてください。

### 停止証跡を取得できない場合

実行中の旧アプリに `LOG_LEVEL=info`・`debug`・`trace` と、`docker logs` で読み取れるログドライバーが必要です。設定ファイルを編集しても、稼働中のコンテナには反映されません。更新を始める前に、旧イメージ ID を控え、保守時間を確保します。通常の停止手順と利用できる運用証跡で終了を確認し、証拠が不足する場合は先にその状態を調査してください。`.weft-deploy.pending` がある場合は元のコンテナと保留記録を保持します。旧アプリを作り直すとコンテナ ID が変わり、元の更新を再開しても完了できません。[保留中の復旧手順](#return-to-routine-operations)に進んでください。

停止前のチェックで更新が拒否された場合など、保留操作がなければ、既存 DB と**同じ旧イメージ**を使い、以下の手順でログを読める設定にして再作成します。readiness を確認してから新たに更新を実行します。

<a id="when-manual-creation-is-necessary"></a>

### 手動でコンテナを作成する場合

DB、イメージ、移行、登録の確認が済んだ場合に限り、停止を確認した旧アプリのコンテナを ID 指定の `docker rm ID` で取り除きます。PostgreSQL を稼働させたまま、アプリを `docker compose up --no-start --no-recreate --no-build --pull never app` で作成します。検証対象のイメージを指定した Compose ファイルだけを使ってください。例えば記録した旧イメージを使用する場合は `WEFT_IMAGE=sha256:... docker compose -f compose.yaml ...` とし、元のプロジェクト・設定ファイル指定を維持します。`docker compose ps -aq app` と `docker inspect` で新しいコンテナのイメージ ID と未起動状態を確認し、その ID に `docker update --restart=no ID`、`docker start ID` を順に実行します。[readiness](Installation-and-Setup-ja#verify-the-first-run)の成功後だけ `docker update --restart=unless-stopped ID` を実行します。確認や再起動設定に失敗したら `docker update --restart=no ID` と `docker stop -t 45 ID` を実行し、停止状態を確認します。

導入ディレクトリは `flock` で排他し、対象 Engine 上の `<project>-weft-deploy-lock` で同じプロジェクトの実行を排他します。手動 Compose 操作や外部 DB ライターはこの排他の対象外です。中断や強制終了でロックが残った場合は、元のスクリプト、一時コンテナと移行処理が終了したことを確認してから、その停止ロックだけを `docker rm <project>-weft-deploy-lock` で削除し、同じコマンドを再試行します。ボリュームと記録を保持してください。

### PostgreSQL 作成の応答を失った場合

未起動の PostgreSQL コンテナとボリュームを setup の記録に照合できれば、同じ `setup` で再開できます。初回起動は、Compose のヘルス状態に加えて `postgres:5432` のTCP受付を最大120回確認してから、認証・DBの同一性・移行履歴を検証します。

所属を照合できない場合は、同じ Engine・プロジェクトの `docker compose ps -a`、PostgreSQL のマウント、ボリュームのラベルを記録してください。プロジェクト名だけで所有を決めず、保留ファイルやラベルを編集して引き継がせないでください。元のコンテナ・ボリュームは保持します。安全に引き継げなければ、専用ディレクトリと未使用のプロジェクト名・ホスト側DBポートで新しい環境を用意します。データがあり得る場合は、取得元を確認できたアーカイブを[バックアップと復旧](Backup-and-Recovery-ja)に沿って別の復元先で検証します。元のDBに上書きしないでください。

<a id="return-to-routine-operations"></a>

### 手動復旧から通常運用へ戻る

1. 保留中は通常の `docker compose start` や `up` を使わないでください。既存コンテナや旧オーバーライドから旧版が起動する可能性があります。元のプロジェクト、DB・ロール・ボリューム、対象イメージ、更新前バックアップを確認します。
2. すでに手動で対象イメージを起動した場合は、再起動ポリシーを無効にし、対象のコンテナ ID を確認してから通常の45秒の猶予で停止させます。元の `setup` または `update` コマンドは、終了コード 0 と、そのコンテナの直近の実行に対応する `shutdown_completed` ログを確認します。証跡が不足する場合は停止状態を維持し、ログ・バックアップ・保留記録を保持して、下記の復旧手順に進んでください。停止ログを作るためだけにアプリを再起動しないでください。未起動の対象は再試行できます。起動失敗時にスクリプトが再起動を無効にして停止を記録した場合は、その実行に限り再試行できます。readiness 確認後、確定前にスクリプトを強制終了すると、この停止記録が残らない場合があります。対象のログレベルが `shutdown_completed` を出力しない設定なら、正常終了しても証跡不足で再開できない場合があります。その場合は手順4に進みます。
3. 確認済みの移行チェックポイントがあれば、同じ `setup` または `update` を実行します。スクリプトは停止済みコンテナのイメージと完全な対象移行履歴を照合し、更新では元のバックアップを検証します。登録は元の指定範囲に再実行し、readiness、再起動ポリシー、イメージ固定まで確定して保留記録を解除します。
4. スクリプトで照合できなければ通常運用に戻さず、保留記録とバックアップを非公開で保持します。元の記録とリソースの対応を復元するか、別プロジェクトの復元先を使います。元のプロジェクトを廃止する場合は、作業と一時コンテナが終了し、切替先の検証が済んでから、旧保留記録・構成・バックアップを元のプロジェクト名とともに非公開で保管します。保留記録の削除で安全確認を省略しないでください。

保留操作のない環境を手動で復元した場合は、復元先のプロジェクト・DB・ボリューム、対応するイメージ、移行完了、必要な登録の成功、旧バックアップの保管を確認し、[再起動を制御した手動起動](#when-manual-creation-is-necessary)を完了します。readiness 成功後、確認済みの PostgreSQL コンテナに `docker update --restart=unless-stopped POSTGRES_CONTAINER_ID` を実行し、`docker inspect` で両サービスのポリシーを確認します。固定先を変更する場合は、実際の app の `.Image` と記録済みの対象 ID を照合し、専用ディレクトリで次の形式の `compose.override.yaml` を非公開で確定します。他のデプロイ操作が終了してから実行します。競合が報告された場合は既存ファイルを確認し、利用者自身で退避してからやり直してください。

```bash
# Record the verified image ID from docker inspect --format '{{.Image}}' APP_CONTAINER_ID.
image_id='sha256:REPLACE_WITH_VERIFIED_ID'
(
  set -e
  [[ $image_id =~ ^sha256:[0-9a-f]{64}$ ]]
  refuse() { printf '%s\n' "$*" >&2; exit 1; }
  exec 9< .
  flock -n 9 || refuse 'Wait for the active deployment operation to finish.'
  [[ ! -e .weft-deploy.pending && ! -L .weft-deploy.pending ]] ||
    refuse 'A pending deployment record exists. Follow the pending-operation recovery procedure.'

  override=compose.override.yaml
  header='# Generated by WEFT deploy.sh. Keep this file with the deployment.'
  for alternate in compose.override.yml docker-compose.override.yml docker-compose.override.yaml; do
    [[ ! -e $alternate && ! -L $alternate ]] || refuse "Compose can auto-select $alternate. Review or move it before retrying."
  done
  [[ ! -L $override ]] || refuse "$override must not be a symbolic link."
  if [[ -e $override ]]; then
    [[ -f $override ]] || refuse "$override is not a regular file."
    mapfile -t pinned < "$override"
    [[ ${#pinned[@]} == 4 && ${pinned[0]} == "$header" && ${pinned[1]} == services: &&
      ${pinned[2]} == '  app:' && ${pinned[3]} =~ ^'    image: 'sha256:[0-9a-f]{64}$ ]] ||
      refuse "A custom $override exists. Review or move it before retrying."
  fi

  umask 077
  file=$(mktemp .weft-deploy.tmp.XXXXXX)
  trap 'rm -f -- "$file"' EXIT
  printf '%s\nservices:\n  app:\n    image: %s\n' "$header" "$image_id" > "$file"
  mv -T -- "$file" "$override"
)
```

終了済み操作のロックが残っている場合は上記の停止確認を行います。元のプロジェクトと設定ファイル指定で `docker compose ps` と `docker compose config --images` を実行し、プロジェクトと固定イメージを確認してから通常運用に戻ります。次回更新には通常の `deploy.sh update` を使います。

<a id="restart-and-delayed-work"></a>

## 再起動後の遅延処理を確認する

1. [通常の稼働確認](#observe-health-and-logs)でreadinessと起動・復旧ログを確認します。
2. 元の各投稿先チャンネルで[`/message schedule list`](Commands-Message-ja#message-schedule-list)を引数なしで実行します。調べたい予約は、[`/message schedule status`](Commands-Message-ja#message-schedule-status)の`id`に保存した予約IDを入力して確認します。完了・取消済みの予約は一覧にないため、控えたIDを使用してください。代替予約を作る前に、実際の投稿先と、結果の投稿リンクがあればその内容を確認します。
3. 予約クローズを設定したスレッド内で、[`/thread status`](Commands-Thread-ja#thread-status)を引数なしで実行します。現在の予約を確認した後、実際のアーカイブ状態を確認してください。statusは処理継続中の状態反映をすべて表示するものではありません。

これらのDiscordコマンドには、それぞれ現在の実行者権限が必要です。結果ごとの次の行動は、[予約投稿](Scheduled-Messages-ja#read-the-status-and-verify-delivery)と[予約クローズ](Scheduled-Thread-Close-ja)で確認してください。再起動しても、期限を過ぎた処理がすべて実行される保証はありません。

- 起動時は受付開始前に保存予約を確認します。最初の定期確認が終わるまでreadinessを待たせることはありません。
- 自動クローズの計測開始時刻の補完は、成功を保証しません。
- 未完了のスレッド操作は、Discordへの要求と結果確認を待つ間、起動中のアプリで追跡します。プロセス終了でその追跡情報は失われ、停止時にすべての変更が完了する保証はありません。再起動後の追加操作の前に、元の応答・現在のスレッド・取得できるログを確認してください。
- [予約クローズ](Scheduled-Thread-Close-ja#execution-and-downtime)と[予約投稿](Scheduled-Messages-ja#late-work-restart-and-retries)は異なる復旧規則に従います。
- 一括選択・一覧の操作部品は無効になります。代替予約の作成前に未確認の送信を調べます。

確認に失敗したら[トラブルシューティング](Troubleshooting-ja#startup-migration-or-readiness-failure)、データ復旧には[バックアップと復旧](Backup-and-Recovery-ja)を使用してください。

<a id="health-check-limits"></a>

## 詳細: ヘルス監視とログ

DB確認の待機は最大2秒です。readinessはキュー確認・修復・Discordとの整合性・次の操作の成功を保証しません。

Composeはコンテナ内で30秒ごとに確認し、1回5秒、3回失敗でunhealthy、起動猶予は60秒です。ヘルスポートは公開しません。unhealthyの場合は不成立の条件を調査してください。その結果だけでは、それ以前のDiscord操作の成否は判断できません。

ヘルスチェックで `unhealthy` になっても Docker はコンテナを再起動しません。Engine による再起動は Compose の PostgreSQL ヘルス条件を待ちません。[原因を調査・解消](Troubleshooting-ja#startup-migration-or-readiness-failure)し、未完了のデプロイは[再試行手順](#recover-a-failed-deployment)に従ってください。
