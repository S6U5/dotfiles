#!/usr/bin/env bash
#
# シェル設定(home/.config/shell/ 以下の共通設定と、bash / zsh の設定本体)を実際に
# 読み込んで動作を検証するテスト。shellcheck は静的検査(`shell=sh` の構文)しか見ないため、
# 「dash / bash / zsh のそれぞれで本当に読み込めるか」「関数が定義されるか」「cd 系が移動しない
# ときに非0を返すか(AGENTS.md「終了コードの決まり」)」は実行しないと分からない。
#
# 使い捨ての $HOME を作り、home/ の該当ファイルをコピーして(home-manager は使わない)、
# nix/home.nix の home.activation と同じ1行のブートストラップファイルを置いてから、
# 各シェルを対話モードで起動して確かめる。実際の $HOME には一切触れない。
#
#   ./scripts/test-shell.sh
#
# 無いシェルは飛ばす(dash / zsh が無い環境でもテスト自体は落ちない。CI 側では必ず入れる)。
set -euo pipefail

DOTFILES_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$DOTFILES_DIR"

pass=0
fail=0
ok() {
  echo "  ok: $*"
  pass=$((pass + 1))
}
ng() {
  echo "  NG: $*" >&2
  fail=$((fail + 1))
}

FAKE_HOME=$(mktemp -d)
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$FAKE_HOME" "$WORK_DIR"' EXIT

# home/ から、シェル起動時に読まれるものだけをコピーする(実行時に外部ツールの有無で挙動が
# 変わらないよう、PATH も最小限にする。fzf / eza / zoxide / starship 等は無い前提で通ること
# =「依存ツールが無い環境でも壊れない」の検証を兼ねる)
mkdir -p "$FAKE_HOME/.config"
cp -R home/.config/shell "$FAKE_HOME/.config/shell"
cp -R home/.config/bash "$FAKE_HOME/.config/bash"
cp -R home/.config/zsh "$FAKE_HOME/.config/zsh"
cp -R home/.local "$FAKE_HOME/.local"
cp home/.zshenv "$FAKE_HOME/.zshenv"
# Nix のプロファイルの bin(中身は空でよい。PATH の並びの確認に使う)
mkdir -p "$FAKE_HOME/.nix-profile/bin"

# nix/home.nix の home.activation.dotfilesShellBootstrap が生成する管理外ファイルと同じ内容
# shellcheck disable=SC2016  # $HOME は起動したシェル側で展開させる(意図的なシングルクォート)
printf '%s\n' '[ -r "$HOME/.config/bash/bashrc" ] && . "$HOME/.config/bash/bashrc"' >"$FAKE_HOME/.bashrc"
# shellcheck disable=SC2016  # 同上
printf '%s\n' '[ -r "$HOME/.config/zsh/zshrc" ] && . "$HOME/.config/zsh/zshrc"' >"$FAKE_HOME/.config/zsh/.zshrc"

# 検証用の git リポジトリ(cdgr の確認に使う)
git -C "$WORK_DIR" init -q
mkdir -p "$WORK_DIR/sub/dir"

# 共通設定を読み込んだあとに実行する検証本体(POSIX sh 互換で書く。3シェルで共有)
# 標準出力に "RESULT <名前> <値>" を並べ、呼び出し側で判定する
CHECKS=$(
  cat <<'EOF'
for f in mkcd cdgr tmpd cdov ov cdod cdode cdic cdgd cdwin herdrs _dotfiles_is_wsl _dotfiles_pick_line; do
  if command -v "$f" >/dev/null 2>&1; then
    echo "RESULT defined:$f yes"
  else
    echo "RESULT defined:$f no"
  fi
done
case ":$PATH:" in
  *":$HOME/.local/bin:"*) echo "RESULT path_local_bin yes" ;;
  *) echo "RESULT path_local_bin no" ;;
esac
# 入れ子のシェルで path_helper が後ろへ回した ~/.local/bin と Nix を、この順で先頭へ戻すこと(重複させない)。
# bash 3.2 は $( ) の中のヒアドキュメントにある入れ子の case を読み違えるため、case を重ねない
_front="$HOME/.local/bin:$HOME/.nix-profile/bin:"
_rest=${PATH#"$_front"}
if [ "$_rest" = "$PATH" ]; then
  echo "RESULT path_front no"
elif [ "$(printf '%s\n' "$PATH" | tr ':' '\n' | grep -cxF -e "$HOME/.local/bin" -e "$HOME/.nix-profile/bin")" != 2 ]; then
  echo "RESULT path_front dup"
else
  echo "RESULT path_front yes"
fi
unset _front _rest
[ -n "${EDITOR:-}" ] && echo "RESULT editor_set yes" || echo "RESULT editor_set no"
[ -n "${XDG_CONFIG_HOME:-}" ] && echo "RESULT xdg_config_home yes" || echo "RESULT xdg_config_home no"
cd "$DOTFILES_TEST_WORK/sub/dir" || exit 97
cdgr 2>/dev/null
echo "RESULT cdgr_rc $?"
echo "RESULT cdgr_pwd $PWD"
cd /
cdgr 2>/dev/null
echo "RESULT cdgr_outside_rc $?"
mkcd "$DOTFILES_TEST_WORK/made/here" 2>/dev/null
echo "RESULT mkcd_rc $?"
echo "RESULT mkcd_pwd $PWD"
tmpd 2>/dev/null
echo "RESULT tmpd_rc $?"
case "$PWD" in
  "${TMPDIR:-/tmp}"/tmpd.*) echo "RESULT tmpd_pwd yes" ;;
  *) echo "RESULT tmpd_pwd no" ;;
esac
rmdir "$PWD" 2>/dev/null
cd /
# 以下は候補が無い(または非 WSL の)環境なので「移動せず非0」が正解
cdod 2>/dev/null
echo "RESULT cdod_rc $?"
cdode 2>/dev/null
echo "RESULT cdode_rc $?"
cdic 2>/dev/null
echo "RESULT cdic_rc $?"
cdgd 2>/dev/null
echo "RESULT cdgd_rc $?"
cdov 2>/dev/null
echo "RESULT cdov_rc $?"
echo "RESULT after_cd_pwd $PWD"
# 内部変数が残っていないこと(init.sh が unset する)
[ -z "${_dotfiles_shell_dir:-}${_dotfiles_file:-}${_dotfiles_os:-}" ] && echo "RESULT internals_unset yes" || echo "RESULT internals_unset no"
EOF
)

# WSL 以外の環境でだけ成り立つ検証(WSL では cdwin が実際に移動する)
if [ -z "${WSL_DISTRO_NAME:-}" ] && ! grep -qi microsoft /proc/version 2>/dev/null; then
  CHECKS="$CHECKS
cdwin 2>/dev/null
echo \"RESULT cdwin_rc \$?\"
_dotfiles_is_wsl
echo \"RESULT is_wsl_rc \$?\""
  EXPECT_WSL=0
else
  EXPECT_WSL=1
fi

# 検証本体はファイルにして各シェルから source する(対話モードの標準入力はスクリプトにできないため)
printf '%s\n' "$CHECKS" >"$WORK_DIR/checks.sh"

# $1: シェル名(表示用) $2: シェルの起動コマンド文字列(checks.sh を source する形で書く)
# 標準エラー出力は空であること(起動時に依存ツール不在でエラーが出ない、の検証)
run_shell() {
  local label=$1 cmd=$2
  local out err
  out=$(mktemp)
  err=$(mktemp)
  # 標準出力・標準エラー出力はシェル自身からファイルへ向ける(pty 経由では分離できないため)。
  # 環境は最小限にし、fzf / eza / zoxide / starship 等が無い前提で通ることも確かめる
  # shellcheck disable=SC2016  # $DOTFILES_TEST_OUT / ERR は起動したシェル側で展開させる
  cmd=$cmd' >"$DOTFILES_TEST_OUT" 2>"$DOTFILES_TEST_ERR"'
  # PATH は、macOS の入れ子のシェルで path_helper が並べ直したあとの形(システムが先、
  # ~/.local/bin と Nix のプロファイルが後ろ)から始める
  local -a envargs=(
    env -i HOME="$FAKE_HOME" PATH="/usr/bin:/bin:$FAKE_HOME/.local/bin:$FAKE_HOME/.nix-profile/bin" TERM=dumb
    DOTFILES_TEST_WORK="$WORK_DIR" DOTFILES_TEST_OUT="$out" DOTFILES_TEST_ERR="$err" TMPDIR="${TMPDIR:-/tmp}"
  )
  # 擬似端末(pty)の下で起動する。CI のように制御端末が無い環境では、zsh を -i で起動しても
  # 端末を開けず「not interactive and can't open terminal」で compinit が中断し、bash も
  # ジョブ制御の警告を出すため。util-linux(Linux)と BSD(macOS)で script の引数の形が違う。
  # script が無ければそのまま実行する(手元に端末があれば問題なく通る)
  local rc=0
  if script --version 2>/dev/null | grep -q util-linux; then
    "${envargs[@]}" script -qec "$cmd" /dev/null >/dev/null 2>&1 </dev/null || rc=$?
  elif command -v script >/dev/null 2>&1; then
    "${envargs[@]}" script -q /dev/null sh -c "$cmd" >/dev/null 2>&1 </dev/null || rc=$?
  else
    "${envargs[@]}" sh -c "$cmd" </dev/null || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    ng "$label: シェルが非0で終了した(rc=$rc)"
    sed 's/^/      /' "$err" >&2
  fi
  # bash は端末(tty)無しで -i 起動すると、設定を読む前にジョブ制御の警告を2行出す。
  # これは起動方法によるもので設定の問題ではないため、この2行だけは無視する
  sed -i -e '/^bash: cannot set terminal process group/d' -e '/^bash: no job control in this shell$/d' "$err"
  if [ -s "$err" ]; then
    ng "$label: 読み込み中に標準エラー出力があった:"
    sed 's/^/      /' "$err" >&2
    # compinit の中断は、fpath 上に他ユーザー所有・グループ書き込み可のディレクトリがあると
    # 安全性監査が端末に問い合わせて止まるのが典型(CI のランナーで起きる)。該当があれば示す
    if grep -q compinit "$err" && command -v zsh >/dev/null 2>&1; then
      echo "      ヒント: compaudit が安全でないと判定したディレクトリ:" >&2
      "${envargs[@]}" zsh -fc 'autoload -Uz compaudit; compaudit' 2>&1 | sed 's/^/        /' >&2 || true
    fi
  else
    ok "$label: 標準エラー出力なし"
  fi

  expect() { # $1: 項目名 $2: 期待値
    local got
    got=$(sed -n "s/^RESULT $1 //p" "$out" | tail -n 1)
    if [ "$got" = "$2" ]; then
      ok "$label: $1 = $2"
    else
      ng "$label: $1 = '${got:-(なし)}'(期待: $2)"
    fi
  }
  for f in mkcd cdgr tmpd cdov ov cdod cdode cdic cdgd cdwin herdrs _dotfiles_is_wsl _dotfiles_pick_line; do
    expect "defined:$f" yes
  done
  expect path_local_bin yes
  expect path_front yes
  expect editor_set yes
  expect xdg_config_home yes
  expect cdgr_rc 0
  expect cdgr_pwd "$(cd "$WORK_DIR" && pwd -P)"
  expect cdgr_outside_rc 1
  expect mkcd_rc 0
  expect mkcd_pwd "$WORK_DIR/made/here"
  expect tmpd_rc 0
  expect tmpd_pwd yes
  expect cdod_rc 1
  expect cdode_rc 1
  expect cdic_rc 1
  expect cdgd_rc 1
  expect cdov_rc 1
  expect after_cd_pwd /
  expect internals_unset yes
  if [ "$EXPECT_WSL" -eq 0 ]; then
    expect cdwin_rc 1
    expect is_wsl_rc 1
  fi
  rm -f "$out" "$err"
}

echo "== 1) POSIX sh(dash)で共通設定 init.sh を読み込む"
if command -v dash >/dev/null 2>&1; then
  # shellcheck disable=SC2016  # 変数は起動したシェル側で展開させる(意図的なシングルクォート)
  run_shell dash 'dash -c ". \"\$HOME/.config/shell/init.sh\"; . \"\$DOTFILES_TEST_WORK/checks.sh\""'
else
  echo "  skip: dash が見つかりません"
fi

echo "== 2) bash $(bash -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"') を対話モードで起動し、ブートストラップ ~/.bashrc 経由で設定本体を読み込む"
# 対話モード(-i)でないと bashrc が先頭で return する
# shellcheck disable=SC2016  # 変数は起動したシェル側で展開させる(意図的なシングルクォート)
run_shell bash 'bash -ic ". \"\$DOTFILES_TEST_WORK/checks.sh\""'

echo "== 3) zsh $(zsh -c 'echo $ZSH_VERSION' 2>/dev/null || echo '(なし)') を対話モードで起動し、~/.zshenv(ZDOTDIR)→ ブートストラップ .zshrc 経由で設定本体を読み込む"
if command -v zsh >/dev/null 2>&1; then
  # shellcheck disable=SC2016  # 変数は起動したシェル側で展開させる(意図的なシングルクォート)
  run_shell zsh 'zsh -ic ". \"\$DOTFILES_TEST_WORK/checks.sh\""'
  if [ -e "$FAKE_HOME/.zcompdump" ] || [ -e "$FAKE_HOME/.config/zsh/.zcompdump" ]; then
    ok "zsh: compinit が実行された(.zcompdump が生成された)"
  else
    ng "zsh: .zcompdump が生成されていない(compinit が動いていない?)"
  fi
else
  echo "  skip: zsh が見つかりません"
fi

echo "== 4) diskreport の集計を、偽の docker と使い捨ての \$HOME で確かめる"
# 実際の $HOME と履歴には触れない(既知パスの一覧は repo のものを読む)
DISK_TEST=$WORK_DIR/diskreport
DISK_STATE=$DISK_TEST/home/.local/state/dotfiles
mkdir -p "$DISK_TEST/bin" "$DISK_STATE" "$DISK_TEST/home/Library/Containers/com.docker.docker" "$DISK_TEST/home/Library/Containers/other.app"
head -c 3145728 /dev/urandom >"$DISK_TEST/home/Library/Containers/com.docker.docker/disk"
head -c 1048576 /dev/urandom >"$DISK_TEST/home/Library/Containers/other.app/data"
# docker system df の実際の形式(最後の行だけ割合が付かない)。-v には diskreport が書式で指定する
# 「種別<TAB>…」の行を返す(I: イメージ、C: コンテナ、V: ボリューム、B: ビルドキャッシュ)
cat >"$DISK_TEST/bin/docker" <<'EOF'
#!/bin/sh
old='2020-01-01 00:00:00 +0000 UTC'
case "$1" in
  info)
    case "$3" in
      *LoggingDriver*) printf '%s\tjson-file\t%s\n' "$FAKE_DOCKER_OS" "$FAKE_DOCKER_ROOT" ;;
      *) printf '%s\n' "$FAKE_DOCKER_OS" ;;
    esac
    ;;
  system)
    if [ "$3" = "-v" ]; then
      printf 'I\t0\t1.2GB\t%s\told/app:1\tsha256:aaaa\n' "$old"
      printf 'I\t1\t300MB\t%s\tused/app:2\tsha256:bbbb\n' "$old"
      printf 'I\t0\t10MB\t%s\t<none>:<none>\tsha256:0123456789abcdef\n' "$old"
      printf 'C\texited\t20MB\t%s\tleft-behind\tsha256:0123456789abcdef0000\n' "$old"
      printf 'C\trunning\t1MB\t%s\tlive\tused/app:2\n' "$old"
      printf 'V\t0\t50MB\tcom.docker.volume.anonymous=\t0123456789abcdef0123\n'
      printf 'V\t0\t40MB\tcom.docker.compose.project=shop,com.docker.compose.volume=db\tshop_db\n'
      printf 'V\t1\t1MB\t\tlive-data\n'
      printf 'B\tfalse\t100MB\t%s\tfalse\n' "$old"
      printf 'B\ttrue\t5MB\t%s\tfalse\n' "$old"
    else
      printf '1.5GB\t1GB (66%%)\tImages\n100MB\t0B (0%%)\tContainers\n2GB\t1GB (50%%)\tLocal Volumes\n500MB\t500MB\tBuild Cache\n'
    fi
    ;;
esac
EOF
chmod +x "$DISK_TEST/bin/docker"
# コンテナのログの置き場(rootless のように読める場所)。docker info の DockerRootDir として返す
mkdir -p "$DISK_TEST/dockerroot/containers/abc"
head -c 2097152 /dev/urandom >"$DISK_TEST/dockerroot/containers/abc/abc-json.log"
# snap の一覧(止まっている古い版が1つ)
cat >"$DISK_TEST/bin/snap" <<'EOF'
#!/bin/sh
printf 'Name    Version   Rev   Tracking       Publisher   Notes\n'
printf 'core22  20240111  1122  latest/stable  canonical*  base,disabled\n'
printf 'core22  20240408  1380  latest/stable  canonical*  base\n'
EOF
chmod +x "$DISK_TEST/bin/snap"
run_diskreport() { # $1: docker info が返す OS 名、残りは diskreport の引数
  local docker_os=$1
  shift
  env -i HOME="$DISK_TEST/home" PATH="$DISK_TEST/bin:/usr/bin:/bin" FAKE_DOCKER_OS="$docker_os" \
    FAKE_DOCKER_ROOT="$DISK_TEST/dockerroot" "$DOTFILES_DIR/home/.local/bin/diskreport" "$@" </dev/null 2>&1
}
expect_in() { # $1: 出力, $2: 探す文字列, $3: 説明
  if grep -qF -- "$2" <<<"$1"; then ok "$3"; else ng "$3(「$2」が出力に無い)"; fi
}
expect_not_in() { # $1: 出力, $2: 探す文字列, $3: 説明
  if grep -qF -- "$2" <<<"$1"; then ng "$3(「$2」が出力にある)"; else ok "$3"; fi
}

out=$(run_diskreport "Ubuntu 24.04") || ng "diskreport が非0で終了(Docker Engine)"
# WSL では df の「全体」(仮想ディスクの上限)を、使用量と並べて出さない
out_wsl=$(env -i HOME="$DISK_TEST/home" PATH="$DISK_TEST/bin:/usr/bin:/bin" WSL_DISTRO_NAME=test FAKE_DOCKER_OS="Ubuntu 24.04" \
  FAKE_DOCKER_ROOT="$DISK_TEST/dockerroot" "$DOTFILES_DIR/home/.local/bin/diskreport" </dev/null 2>&1) || ng "diskreport が非0で終了(WSL の器)"
expect_in "$out_wsl" "(仮想ディスクの上限は " "diskreport: WSL では仮想ディスクの上限だと分かる形で出す"
if ! grep -qi microsoft /proc/version 2>/dev/null; then
  expect_in "$out" "のファイルシステム: 使用 " "diskreport: WSL 以外では器を出す"
  expect_not_in "$out" "仮想ディスクの上限" "diskreport: WSL 以外では上限の注記を出さない"
fi
expect_in "$out" "4.1G  vm:docker" "Docker Engine: 全行のサイズが足される"
expect_in "$out" "Docker の未使用分 2.5G" "Docker Engine: 未使用分も全行が足される"
expect_not_in "$out" "8589934592" "Docker Engine: 桁あふれしない"
# Docker の内訳: 合計と戻せる量は docker system df の値、候補は使われていないものだけ
expect_in "$out" "1.5G(戻せる 1.0G)  コンテナが使っていないもの 2 個(名前なし 1 個)" "Docker の内訳: イメージの合計と使っていないものの数"
expect_in "$out" "日前  old/app:1" "Docker の内訳: 使っていないイメージを作られた日付きで出す"
expect_in "$out" "(名前なし) 0123456789ab" "Docker の内訳: 名前の無いイメージは短い ID で出す"
expect_not_in "$out" "日前  used/app:2" "Docker の内訳: コンテナが使っているイメージは候補に出さない"
expect_in "$out" "left-behind(0123456789ab。終了)" "Docker の内訳: 止まっているコンテナを出す"
expect_not_in "$out" "日前  live(" "Docker の内訳: 動いているコンテナは候補に出さない"
expect_in "$out" "名前なし  0123456789ab" "Docker の内訳: つながっていない名前なしのボリュームを出す"
expect_in "$out" "compose: shop  shop_db" "Docker の内訳: compose のボリュームはプロジェクト名を添える"
expect_not_in "$out" "live-data" "Docker の内訳: つながっているボリュームは候補に出さない"
expect_in "$out" "使っていないもの 1 件(最後に使ってから 30 日より前: 1 件、100.0M)" "Docker の内訳: 古いビルドキャッシュを数える"
expect_in "$out" "docker volume prune" "Docker の内訳: 消し方を案内する"
if [ "$(uname -s)" != Darwin ]; then
  expect_in "$out" "コンテナのログ(json-file。docker system df には出ない): 2.0M" "Docker の内訳: 読めるならコンテナのログを測る"
  if [ ! -r /etc/docker/daemon.json ] || ! grep -q '"max-size"' /etc/docker/daemon.json; then
    expect_in "$out" "コンテナのログに上限がありません" "Docker の内訳: ログに上限が無いことを知らせる"
  fi
else
  expect_not_in "$out" "コンテナのログ" "Docker の内訳: macOS ではログを見ない(VM の中にあるため)"
fi
out_desktop=$(run_diskreport "Docker Desktop") || ng "diskreport が非0で終了(Docker Desktop のログ)"
expect_not_in "$out_desktop" "コンテナのログ" "Docker の内訳: Docker Desktop ではログを見ない"
expect_in "$out" "0K  core22(版 1122)" "snap: 止まっている古い版を出す"
expect_not_in "$out" "core22(版 1380)" "snap: 使っている版は出さない"
expect_in "$out" "snap remove" "snap: 消し方を案内する"

# 桁あふれしていた頃の履歴が残っていても、前回比に出さない
printf '%s\tcat:vm\t9223372036854775807\n' "$(($(date +%s) - 100))" >"$DISK_STATE/diskreport.tsv"
out=$(run_diskreport "Docker Desktop") || ng "diskreport が非0で終了(Docker Desktop)"
expect_not_in "$out" "vm:docker" "Docker Desktop: docker system df を会計に足さない"
expect_in "$out" "Docker の未使用分 2.5G" "Docker Desktop: 未使用分は表示する"
expect_in "$out" "仮想ディスク・コンテナ: 3.0M" "入れ子: カテゴリが違えば内側のカテゴリで数える"
expect_in "$out" "アプリデータ・キャッシュ: 1.0M" "入れ子: 外側のカテゴリからは引く"
expect_not_in "$out" "8589934592" "履歴の異常値を前回比に使わない"

# 見かけだけ大きい疎ファイルは、大きいファイルの索引に載せない
dd if=/dev/null of="$DISK_TEST/home/sparse.img" bs=1 seek=1073741824 count=0 2>/dev/null
run_diskreport "Ubuntu 24.04" scan >/dev/null || ng "diskreport scan が非0で終了"
if [ -f "$DISK_STATE/diskindex-bigfiles.tsv" ] && ! grep -qF "sparse.img" "$DISK_STATE/diskindex-bigfiles.tsv"; then
  ok "大きいファイル: 疎ファイルを実使用量で除外する"
else
  ng "大きいファイル: 疎ファイルが索引に載っている(または索引が無い)"
fi

# ディレクトリ名の改行とタブで偽造できる索引の行を、算術式として評価しない。
# /bin/sh が dash の環境でも確かめられるよう bash で動かす(式の中身は使い捨ての $HOME に空ファイルを作るだけ)
# shellcheck disable=SC2016  # $(...) と $HOME は偽の行の文字列そのもの(ここでは展開しない)
forged='1+HOME[$(: >"$HOME/injected")]'
printf '#time\t%s\n%s\ty\n4096\t%s\n' "$(date +%s)" "$forged" "$DISK_TEST/home/real" >"$DISK_STATE/diskindex-home.tsv"
printf '#time\t%s\n%s\ty\n1024\t%s\n' "$(date +%s)" "$forged" "$DISK_TEST/home/real" >"$DISK_STATE/diskindex-home.tsv.prev"
out=$(env -i HOME="$DISK_TEST/home" PATH="$DISK_TEST/bin:/usr/bin:/bin" FAKE_DOCKER_OS="Ubuntu 24.04" \
  bash "$DOTFILES_DIR/home/.local/bin/diskreport" </dev/null 2>&1) || ng "diskreport が非0で終了(偽造した索引)"
if [ -e "$DISK_TEST/home/injected" ]; then
  ng "索引: 偽造した行の第1列がコマンドとして実行された"
else
  ok "索引: 偽造した行の第1列を評価しない"
fi
expect_in "$out" "+3.0M      4.0M  $DISK_TEST/home/real" "索引: 偽造した行があっても、普通の行の前回比は出る"

# 開発成果物: 最後に触った日と、90 日以上触っていないものの合計を出す。索引のあとで消えたものと、
# ツールやアプリの入れ物の中(エディタの拡張機能、~/Library)は数えない
mkdir -p "$DISK_TEST/home/old-proj/node_modules" "$DISK_TEST/home/new-proj/.venv" \
  "$DISK_TEST/home/.editor/extensions/ext-1/dist" "$DISK_TEST/home/Library/pnpm/global/node_modules"
echo '{}' >"$DISK_TEST/home/old-proj/package.json"
: >"$DISK_TEST/home/new-proj/.venv/pyvenv.cfg"
echo '{}' >"$DISK_TEST/home/.editor/extensions/ext-1/package.json"
echo '{}' >"$DISK_TEST/home/Library/pnpm/global/package.json"
touch -t 202001010000 "$DISK_TEST/home/old-proj/package.json" "$DISK_TEST/home/old-proj/node_modules" "$DISK_TEST/home/old-proj"
printf '#time\t%s\n4096\t%s\n2048\t%s\n1024\t%s\n8192\t%s\n8192\t%s\n' "$(date +%s)" "$DISK_TEST/home/old-proj/node_modules" \
  "$DISK_TEST/home/new-proj/.venv" "$DISK_TEST/home/gone-proj/node_modules" \
  "$DISK_TEST/home/.editor/extensions/ext-1/dist" "$DISK_TEST/home/Library/pnpm/global/node_modules" >"$DISK_STATE/diskindex-home.tsv"
rm -f "$DISK_STATE/diskindex-home.tsv.prev"
out=$(run_diskreport "Ubuntu 24.04") || ng "diskreport が非0で終了(開発成果物)"
expect_in "$out" "日前  $DISK_TEST/home/old-proj/node_modules" "開発成果物: 最後に触った日を出す"
expect_in "$out" "今日  $DISK_TEST/home/new-proj/.venv" "開発成果物: 今日触ったものは「今日」"
expect_in "$out" "90 日以上触っていないもの: 1 件、合計 4.0M" "開発成果物: 長く触っていないものの合計を出す"
expect_in "$out" "合計 6.0M(2 件" "開発成果物: 索引のあとで消えたものと、ツールやアプリの入れ物の中は数えない"
expect_in "$out" "cachesweep --projects" "開発成果物: 消し方を案内する"

echo "== 5) cachesweep が入っているツールだけを表示し、WSL では Windows 側も数えるか"
# Windows 側は偽の powershell.exe が返す行の表示だけを確かめる(PowerShell の中身は動かない)
SWEEP_TEST=$WORK_DIR/cachesweep
mkdir -p "$SWEEP_TEST/bin" "$SWEEP_TEST/home/.cargo/registry/index"
head -c 4096 /dev/urandom >"$SWEEP_TEST/home/.cargo/registry/index/crate"
cat >"$SWEEP_TEST/bin/powershell.exe" <<'EOF'
#!/bin/sh
printf 'npm\t2097152\tC:\\Users\\me\\AppData\\Local\\npm-cache\tFalse\r\n'
printf 'scoop\t1024\tC:\\Users\\me\\scoop\\cache\tTrue\r\n'
EOF
chmod +x "$SWEEP_TEST/bin/powershell.exe"
run_cachesweep() { # 引数は env に渡す追加の環境変数
  env -i HOME="$SWEEP_TEST/home" PATH="$SWEEP_TEST/bin:/usr/bin:/bin" "$@" \
    "$DOTFILES_DIR/home/.local/bin/cachesweep" </dev/null 2>&1
}
out=$(run_cachesweep WSL_DISTRO_NAME=test) || ng "cachesweep が非0で終了"
expect_in "$out" "cargo" "cachesweep: 入っているツールを検出する"
expect_not_in "$out" "yarn" "cachesweep: 入っていないツールは出さない"
expect_in "$out" "2.0G  C:\\Users\\me\\AppData\\Local\\npm-cache" "cachesweep: WSL では Windows 側のサイズを出す"
expect_in "$out" "上限時間で打ち切り" "cachesweep: 打ち切ったことを出す"
expect_in "$out" "合計" "cachesweep: Windows 側の合計を出す"
if ! grep -qi microsoft /proc/version 2>/dev/null; then
  out=$(run_cachesweep) || ng "cachesweep が非0で終了(WSL 以外)"
  expect_not_in "$out" "Windows 側" "cachesweep: WSL 以外では Windows 側を数えない"
fi

# apt の不要パッケージ: 試し実行(-s)の結果から件数と申告サイズを出す(偽の apt-get と dpkg-query)
cat >"$SWEEP_TEST/bin/apt-get" <<'EOF'
#!/bin/sh
[ "$1 $2" = "-s autoremove" ] || exit 1
echo "NOTE: This is only a simulation!"
echo "Remv libold1 [1.0]"
echo "Remv libold2:amd64 [2.0]"
EOF
printf '#!/bin/sh\nprintf "1024\\n2048\\n"\n' >"$SWEEP_TEST/bin/dpkg-query"
chmod +x "$SWEEP_TEST/bin/apt-get" "$SWEEP_TEST/bin/dpkg-query"
out=$(run_cachesweep) || ng "cachesweep が非0で終了(apt)"
expect_in "$out" "2 件、約 3.0M" "cachesweep: autoremove の候補の件数とサイズを出す"
expect_in "$out" "libold2:amd64" "cachesweep: autoremove の候補の名前を出す"
expect_in "$out" "--apt-autoremove" "cachesweep: autoremove の消し方を案内する"
rm -f "$SWEEP_TEST/bin/apt-get" "$SWEEP_TEST/bin/dpkg-query"

echo "== 5b) cachesweep --projects が索引の開発成果物を一覧にし、選んだものだけを消すか"
# 一覧は diskreport の索引(偽物)から取る。対話は script で端末のふりをして答えを流し込む
PROJ_HOME=$SWEEP_TEST/projhome
PROJ_STATE=$PROJ_HOME/.local/state/dotfiles
mkdir -p "$SWEEP_TEST/gitbin" "$PROJ_STATE" "$PROJ_HOME/proj-a/node_modules/x" "$PROJ_HOME/proj-b/.venv" \
  "$PROJ_HOME/proj-c/dist" "$PROJ_HOME/proj-d/node_modules" "$PROJ_HOME/.editor/extensions/ext-1/dist"
echo '{}' >"$PROJ_HOME/.editor/extensions/ext-1/package.json"
echo '{}' >"$PROJ_HOME/proj-a/package.json"
echo '{}' >"$PROJ_HOME/proj-a/package-lock.json"
: >"$PROJ_HOME/proj-b/.venv/pyvenv.cfg"
echo '{}' >"$PROJ_HOME/proj-c/package.json"
echo x >"$PROJ_HOME/proj-c/dist/a.js"
have_git=0
if command -v git >/dev/null 2>&1; then
  ln -s "$(command -v git)" "$SWEEP_TEST/gitbin/git"
  git -C "$PROJ_HOME/proj-c" -c init.defaultBranch=main init -q && git -C "$PROJ_HOME/proj-c" add dist/a.js && have_git=1
fi
printf '#time\t%s\n3072\t%s\n2048\t%s\n1024\t%s\n512\t%s\n100\t%s\n100\t%s\n' "$(date +%s)" "$PROJ_HOME/proj-a/node_modules" \
  "$PROJ_HOME/proj-b/.venv" "$PROJ_HOME/proj-c/dist" "$PROJ_HOME/proj-d/node_modules" "$PROJ_HOME/gone/node_modules" \
  "$PROJ_HOME/.editor/extensions/ext-1/dist" >"$PROJ_STATE/diskindex-home.tsv"
# PATH に fzf は入れない(番号で選ぶ道を通す。fzf で選ぶ道は、最後に偽の fzf を足して通す)
PROJ_PATH=$SWEEP_TEST/gitbin:/usr/bin:/bin
# 端末のふりをして動かす。答えを入れ終わってもしばらくパイプを開けておく(macOS の script は、入力が尽きると
# すぐ EOF を送り、答えより先に届くことがあるため)。$1: 入れる答え、残り: コマンド
in_pty() {
  local answers=$1
  shift
  {
    printf '%b' "$answers"
    sleep 2
  } | if script --version >/dev/null 2>&1; then
    script -qec "$(printf '%q ' "$@")" /dev/null
  else
    script -q /dev/null "$@"
  fi
}
SWEEP=$DOTFILES_DIR/home/.local/bin/cachesweep

out=$(env -i HOME="$PROJ_HOME" PATH="$PROJ_PATH" "$SWEEP" --projects </dev/null 2>&1) || ng "cachesweep --projects が非0で終了(端末なし)"
expect_in "$out" "/proj-a/node_modules(package-lock.json から戻せる)" "--projects: ロックファイルから戻せると出す"
expect_in "$out" "/proj-b/.venv(注意: 戻し方が分からない" "--projects: 戻し方の分からない仮想環境に注意を付ける"
expect_in "$out" "/proj-d/node_modules(package.json が無いので消さない)" "--projects: 印の無いものは消さない側に出す"
expect_not_in "$out" "gone/node_modules" "--projects: 索引のあとで消えたものは出さない"
expect_not_in "$out" "ext-1/dist" "--projects: エディタの拡張機能の中のものは出さない"
expect_in "$out" "端末で cachesweep --projects を実行すると" "--projects: 端末でなければ聞かない"
if [ "$have_git" -eq 1 ]; then
  expect_in "$out" "/proj-c/dist(git で管理されているので消さない)" "--projects: git の管理下のものは消さない"
fi
if [ -d "$PROJ_HOME/proj-a/node_modules" ]; then ok "--projects: 端末でなければ何も消さない"; else ng "--projects: 端末でないのに消した"; fi

if command -v script >/dev/null 2>&1; then
  out=$(in_pty '9\n' env -i HOME="$PROJ_HOME" PATH="$PROJ_PATH" TERM=dumb "$SWEEP" --projects 2>&1 || true)
  expect_in "$out" "番号の書き方が分かりません" "--projects: 範囲外の番号は受け付けない"
  # 1 と 2 を選び、戻し方の分からない .venv は「残す」、最後の確認は y
  out=$(in_pty '1 2\nn\ny\n' env -i HOME="$PROJ_HOME" PATH="$PROJ_PATH" TERM=dumb "$SWEEP" --projects 2>&1 || true)
  expect_in "$out" "消しました: ~/proj-a/node_modules" "--projects: 選んだものを消す"
  if [ ! -e "$PROJ_HOME/proj-a/node_modules" ] && [ -d "$PROJ_HOME/proj-b/.venv" ] && [ -d "$PROJ_HOME/proj-c/dist" ] && [ -d "$PROJ_HOME/proj-d/node_modules" ]; then
    ok "--projects: 選んだものだけを消し、注意付きで「残す」と答えたものは残す"
  else
    ng "--projects: 消したものが違う"
  fi
  # fzf で選ぶ道(偽の fzf は先頭の行=いま1番の .venv を選ぶ)。注意付きも y で消す
  mkdir -p "$SWEEP_TEST/fzfbin"
  printf '#!/bin/sh\nhead -n 1\n' >"$SWEEP_TEST/fzfbin/fzf"
  chmod +x "$SWEEP_TEST/fzfbin/fzf"
  out=$(in_pty 'y\ny\n' env -i HOME="$PROJ_HOME" PATH="$SWEEP_TEST/fzfbin:$PROJ_PATH" TERM=dumb "$SWEEP" --projects 2>&1 || true)
  if [ ! -e "$PROJ_HOME/proj-b/.venv" ] && [ -d "$PROJ_HOME/proj-d/node_modules" ]; then
    ok "--projects: fzf で選んだものを、注意に y と答えたら消す"
  else
    ng "--projects: fzf で選んだものが消えていない(または別のものが消えた)"
  fi
else
  echo "  skip: script が無いので、対話で消す流れは確かめません"
fi

# diskreport scan は、端末で打ったときだけ $HOME の外も root で数える(偽の sudo と小さな木で確かめる)
SYS_TEST=$WORK_DIR/diskreport-system
SYS_HOME=$SYS_TEST/root/home/u
mkdir -p "$SYS_TEST/bin" "$SYS_HOME/work" "$SYS_TEST/root/var/lib/docker/overlay2" "$SYS_TEST/root/var/log" "$SYS_TEST/root/root"
head -c 3145728 /dev/urandom >"$SYS_HOME/work/big"
head -c 2097152 /dev/urandom >"$SYS_TEST/root/var/lib/docker/overlay2/layer"
head -c 1048576 /dev/urandom >"$SYS_TEST/root/root/cache"
cat >"$SYS_TEST/bin/sudo" <<'EOF'
#!/bin/sh
: >"$(dirname "$0")/sudo-called"
while [ $# -gt 0 ]; do case "$1" in -*) shift ;; *) break ;; esac; done
[ $# -eq 0 ] || exec "$@"
EOF
chmod +x "$SYS_TEST/bin/sudo"
run_sys() { # 引数: diskreport の引数
  env -i HOME="$SYS_HOME" PATH="$SYS_TEST/bin:/usr/bin:/bin" TERM=dumb \
    DOTFILES_DISKREPORT_SYSTEM_ROOT="$SYS_TEST/root" "$DOTFILES_DIR/home/.local/bin/diskreport" "$@"
}
SYS_INDEX=$SYS_HOME/.local/state/dotfiles/diskindex-system.tsv
run_sys scan </dev/null >/dev/null 2>&1 || ng "diskreport scan が非0で終了(端末なし)"
if [ -e "$SYS_INDEX" ]; then ng "diskreport scan: 端末でないのに \$HOME の外を数えた"; else ok "diskreport scan: 端末でなければ \$HOME の外は数えない"; fi
out=$(in_pty "" env -i HOME="$SYS_HOME" PATH="$SYS_TEST/bin:/usr/bin:/bin" TERM=dumb \
  DOTFILES_DISKREPORT_SYSTEM_ROOT="$SYS_TEST/root" "$DOTFILES_DIR/home/.local/bin/diskreport" scan 2>&1 | tr -d '\r') ||
  ng "diskreport scan が非0で終了(端末)"
if [ -f "$SYS_INDEX" ]; then ok "diskreport scan: 端末なら \$HOME の外の索引を作る"; else ng "diskreport scan: \$HOME の外の索引が無い"; fi
expect_in "$out" "== 詳細: \$HOME の外" "diskreport: \$HOME の外の詳細を出す"
expect_in "$out" "$SYS_TEST/root/var/lib/docker  … Docker Engine のデータ" "diskreport: root の場所に、何のデータかを添える"
expect_in "$out" "$SYS_TEST/root/root  … root のホーム" "diskreport: root のホームも出す"
sys_part=$(sed -n '/^== 詳細: \$HOME の外/,/^$/p' <<<"$out")
expect_not_in "$sys_part" "$SYS_TEST/root/home" "diskreport: \$HOME とその親は \$HOME の外の詳細に出さない"
if [ "$(id -u)" -ne 0 ]; then
  if [ -e "$SYS_TEST/bin/sudo-called" ]; then ok "diskreport scan: root でなければ sudo を使う"; else ng "diskreport scan: sudo を使っていない"; fi
fi

echo "== 6) diskreport windows が PowerShell の集計結果を索引にして表示するか"
# 偽の powershell.exe が返す行の扱いだけを確かめる(PowerShell の中身は動かない)
WIN_TEST=$WORK_DIR/diskreport-windows
mkdir -p "$WIN_TEST/bin" "$WIN_TEST/home"
cat >"$WIN_TEST/bin/powershell.exe" <<'EOF'
#!/bin/sh
if [ -n "${FAKE_PS_CUT:-}" ]; then
  printf '#cut\r\n#denied\t0\r\n'
  exit 0
fi
printf '2097152\tC:\\Users\\me\\Videos\r\n'
printf '3145728\tC:\\Users\\me\\AppData\\Local\\Docker\r\n'
printf '3145728\tC:\\Users\\me\\AppData\\Local\r\n'
printf '3145728\tC:\\Users\\me\\AppData\r\n'
printf '5242880\tC:\\Users\\me\r\n'
printf '5242880\tC:\\Users\r\n'
printf '5242880\tC:\r\n'
printf 'not a size line\r\n'
printf '#file\t16777216\tC:\\pagefile.sys\r\n'
printf '#file\t52428800\tC:\\Users\\me\\AppData\\Local\\wsl\\{abc}\\ext4.vhdx\r\n'
printf '#file\t8388608\tC:\\Users\\me\\AppData\\Local\\Docker\\wsl\\disk\\docker_data.vhdx\r\n'
printf '#file\t4194304\tD:\\old\\disk.vhdx\r\n'
printf '#denied\t3\r\n'
EOF
chmod +x "$WIN_TEST/bin/powershell.exe"
# 登録されている WSL(Lxss の BasePath)
cat >"$WIN_TEST/bin/reg.exe" <<'EOF'
#!/bin/sh
printf 'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss\\{abc}\r\n'
printf '    DistributionName    REG_SZ    Ubuntu\r\n'
printf '    BasePath    REG_SZ    C:\\Users\\me\\AppData\\Local\\wsl\\{abc}\r\n'
EOF
chmod +x "$WIN_TEST/bin/reg.exe"
run_diskreport_windows() { # 引数は env に渡す追加の環境変数
  env -i HOME="$WIN_TEST/home" PATH="$WIN_TEST/bin:/usr/bin:/bin" WSL_DISTRO_NAME=test "$@" \
    "$DOTFILES_DIR/home/.local/bin/diskreport" windows </dev/null 2>&1
}
WIN_INDEX=$WIN_TEST/home/.local/state/dotfiles/diskindex-windows.tsv
out=$(run_diskreport_windows FAKE_PS_CUT=1) || ng "diskreport windows が非0で終了(打ち切り)"
expect_in "$out" "数え終わりませんでした" "diskreport windows: 打ち切ったことを出す"
if [ -e "$WIN_INDEX" ]; then ng "diskreport windows: 打ち切ったのに索引を保存した"; else ok "diskreport windows: 打ち切ったら索引を保存しない"; fi
out=$(run_diskreport_windows) || ng "diskreport windows が非0で終了"
expect_in "$out" 'C:\Users\me\Videos' "diskreport windows: 大きい順に出す"
expect_in "$out" "読めなかったフォルダ: 3 個" "diskreport windows: 読めなかったフォルダの数を出す"
expect_in "$out" "docker" "diskreport windows: アプリ別に出す"
expect_not_in "$out" "not a size line" "diskreport windows: 数字で始まらない行は索引に入れない"
expect_in "$out" '16.0G  C:\pagefile.sys  ページファイル' "diskreport windows: ドライブ直下の大きいファイルに名前と説明を付ける"
expect_in "$out" "OS・システム: 16.0G" "diskreport windows: ドライブ直下の大きいファイルを OS・システムに入れる"
expect_in "$out" 'ext4.vhdx  WSL(Ubuntu)' "diskreport windows: 登録されている WSL の仮想ディスクを見分ける"
expect_in "$out" 'docker_data.vhdx  Docker Desktop' "diskreport windows: Docker Desktop の仮想ディスクを見分ける"
expect_in "$out" 'D:\old\disk.vhdx  どこにも登録されていない' "diskreport windows: 登録されていない仮想ディスクを出す"
out=$(run_diskreport_windows) || ng "diskreport windows が非0で終了(2回目)"
expect_in "$out" '±0      2.0G  C:\Users\me\Videos' "diskreport windows: バックスラッシュを含むパスでも前回の索引と突き合わせる"

# 本物の PowerShell があれば、索引を作るスクリプトそのものを動かす(ドライブの根を作業用のフォルダに替える。
# Windows の API(GetCompressedFileSizeW)は無いので、見かけの大きさに戻る道を通る)
if command -v pwsh >/dev/null 2>&1; then
  PS_ROOT=$WIN_TEST/drive
  mkdir -p "$PS_ROOT/Windows" "$PS_ROOT/Users/me/vm" "$PS_ROOT/small"
  dd if=/dev/null of="$PS_ROOT/pagefile.sys" bs=1 seek=314572800 2>/dev/null
  dd if=/dev/null of="$PS_ROOT/Windows/skipped.bin" bs=1 seek=314572800 2>/dev/null
  head -c 2097152 /dev/urandom >"$PS_ROOT/Users/me/vm/old.vhdx"
  head -c 4096 /dev/urandom >"$PS_ROOT/small/a.txt"
  cat >"$WIN_TEST/bin/powershell.exe" <<EOF
#!/usr/bin/env bash
s=\$4
s=\${s/"\\\$root = 'C:\\\\';"/"\\\$root = '$PS_ROOT/';"}
exec "$(command -v pwsh)" -NoProfile -NonInteractive -Command "\$s"
EOF
  chmod +x "$WIN_TEST/bin/powershell.exe"
  rm -f "$WIN_INDEX" "$WIN_TEST/home/.local/state/dotfiles/diskindex-windows-files.tsv"
  out=$(run_diskreport_windows) || ng "diskreport windows が非0で終了(pwsh)"
  WIN_FILES=$WIN_TEST/home/.local/state/dotfiles/diskindex-windows-files.tsv
  if grep -qF "$PS_ROOT/pagefile.sys" "$WIN_FILES" 2>/dev/null; then ok "diskreport windows(pwsh): ドライブ直下の大きいファイルを拾う"; else ng "diskreport windows(pwsh): ドライブ直下の大きいファイルを拾っていない"; fi
  if grep -qF "$PS_ROOT/Users/me/vm/old.vhdx" "$WIN_FILES" 2>/dev/null; then ok "diskreport windows(pwsh): 深い場所の仮想ディスクを拾う"; else ng "diskreport windows(pwsh): 仮想ディスクを拾っていない"; fi
  if grep -qF "skipped.bin" "$WIN_FILES" 2>/dev/null; then ng "diskreport windows(pwsh): Windows フォルダの中まで数えた"; else ok "diskreport windows(pwsh): Windows フォルダは数えない"; fi
  if grep -qF "a.txt" "$WIN_FILES" 2>/dev/null; then ng "diskreport windows(pwsh): 小さいファイルまで拾った"; else ok "diskreport windows(pwsh): 小さいファイルは拾わない"; fi
else
  echo "  skip: pwsh が無いので、索引を作る PowerShell のスクリプトを本物で動かす確認を飛ばす"
fi

echo "== 7) pkgwhere が出どころ(dotfiles の Nix・自作・Homebrew・それ以外)を見分けるか"
# 偽の Nix ストア・home-manager の世代・Homebrew の置き場を作業用ディレクトリの下に作る
# (判定はパスの形と、リンクが同じファイルを指すかだけで行うので、本物の /nix/store は要らない)
PKG_TEST=$WORK_DIR/pkgwhere
PH=$PKG_TEST/home
STORE=$PKG_TEST/nix/store
BREW=$PKG_TEST/brew
HM_GEN=$PH/.local/state/nix/profiles/home-manager
mk_exe() {
  mkdir -p "$(dirname "$1")"
  printf '#!/bin/sh\n' >"$1"
  chmod +x "$1"
}
RG_PKG=$STORE/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-ripgrep-15.2.0
UV_PKG=$STORE/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-uv-0.13.5
CARGO_PKG=$STORE/cccccccccccccccccccccccccccccccc-cargo-1.98.1
mk_exe "$RG_PKG/bin/rg"
mk_exe "$UV_PKG/bin/uv"
mk_exe "$CARGO_PKG/bin/cargo"
mkdir -p "$HM_GEN/home-path/bin" "$PH/.nix-profile/bin" "$PH/.local/bin"
ln -s "$RG_PKG/bin/rg" "$HM_GEN/home-path/bin/rg"
ln -s "$UV_PKG/bin/uv" "$HM_GEN/home-path/bin/uv"
ln -s "$HM_GEN/home-path/bin/rg" "$PH/.nix-profile/bin/rg"
ln -s "$HM_GEN/home-path/bin/uv" "$PH/.nix-profile/bin/uv"
# dotfiles の外で nix profile install したもの
ln -s "$CARGO_PKG/bin/cargo" "$PH/.nix-profile/bin/cargo"
# Homebrew: 自分で入れた ripgrep(PATH で Nix の rg より先に来る)と、依存で入った libfoo
mk_exe "$BREW/bin/brew"
mk_exe "$BREW/Cellar/ripgrep/14.0.0/bin/rg"
ln -s ../Cellar/ripgrep/14.0.0/bin/rg "$BREW/bin/rg"
printf '{\n  "installed_on_request": true\n}\n' >"$BREW/Cellar/ripgrep/14.0.0/INSTALL_RECEIPT.json"
mkdir -p "$BREW/Cellar/libfoo/1.0"
printf '{\n  "installed_on_request": false\n}\n' >"$BREW/Cellar/libfoo/1.0/INSTALL_RECEIPT.json"
# uv tool、~/.local/bin に手で置いたもの、dotfiles の自作コマンドへのリンク、cargo install
mk_exe "$PH/.local/share/uv/tools/ruff/bin/ruff"
ln -s "$PH/.local/share/uv/tools/ruff/bin/ruff" "$PH/.local/bin/ruff"
mk_exe "$PH/.local/bin/mytool"
ln -s "$DOTFILES_DIR/home/.local/bin/diskreport" "$PH/.local/bin/diskreport"
mk_exe "$PH/.cargo/bin/mdgrid"
printf '[v1]\n"mdgrid 0.4.0 (registry+https://github.com/rust-lang/crates.io-index)" = ["mdgrid"]\n' >"$PH/.cargo/.crates.toml"
run_pkgwhere() {
  env -i HOME="$PH" PATH="$BREW/bin:$PH/.local/bin:$PH/.nix-profile/bin:$PH/.cargo/bin:/usr/bin:/bin" \
    "$DOTFILES_DIR/home/.local/bin/pkgwhere" "$@" </dev/null 2>&1
}
expect_line() { # $1: 出力, $2: 行全体に合う拡張正規表現, $3: 説明
  if grep -qE -- "$2" <<<"$1"; then ok "$3"; else ng "$3(/$2/ に合う行が無い)"; fi
}
out=$(run_pkgwhere) || ng "pkgwhere が非0で終了"
expect_line "$out" '^  uv +dotfiles · Nix\(uv 0\.13\.5\)$' "pkgwhere: home-manager で入れたものを dotfiles · Nix と出す"
expect_line "$out" '^  brew +OS · Homebrew\(本体\)$' "pkgwhere: brew 本体を Homebrew と出す"
expect_line "$out" '^  cargo +個別 · nix profile\(cargo 1\.98\.1\)$' "pkgwhere: nix profile で入れたものを dotfiles の外と出す"
expect_in "$out" "ripgrep 15.2.0" "pkgwhere: home-manager の世代のパッケージを名前とバージョンで並べる"
expect_in "$out" "要らなければ: brew uninstall ripgrep" "pkgwhere: Nix の rg を隠す Homebrew の消し方を案内する"
expect_line "$out" '^  Homebrew +1  ripgrep$' "pkgwhere: Homebrew は自分で入れたものだけを出す"
expect_not_in "$out" "libfoo" "pkgwhere: Homebrew の依存で入ったものは出さない"
expect_line "$out" '^  nix profile +1  cargo$' "pkgwhere: nix profile の分を home-manager の分と分ける"
expect_line "$out" '^  uv tool +1  ruff$' "pkgwhere: uv tool を出す"
expect_line "$out" '^  cargo install +1  mdgrid$' "pkgwhere: cargo install を出す"
expect_line "$out" '^  ~/\.local/bin +1  mytool$' "pkgwhere: ~/.local/bin は手で置いたものだけを出す(uv tool と自作は除く)"
expect_not_in "$out" "$PH" "pkgwhere: \$HOME は ~ にして出す"
out=$(run_pkgwhere rg) || ng "pkgwhere rg が非0で終了"
expect_line "$out" "^  ✓ $BREW/bin/rg +OS · Homebrew\(ripgrep\)$" "pkgwhere rg: PATH で先のものに ✓ を付ける"
expect_line "$out" '^    ~/\.nix-profile/bin/rg +dotfiles · Nix\(ripgrep 15\.2\.0\)$' "pkgwhere rg: 隠れている Nix の版も出す"
out=$(run_pkgwhere diskreport cdgr) || ng "pkgwhere diskreport cdgr が非0で終了"
expect_line "$out" '^  ✓ ~/\.local/bin/diskreport +dotfiles · 自作$' "pkgwhere: dotfiles の自作コマンドを見分ける"
expect_in "$out" "home/.config/shell/functions.sh のシェル関数" "pkgwhere: dotfiles のシェル関数を見分ける"
if out=$(run_pkgwhere no-such-command-x); then
  ng "pkgwhere: 見つからないのに 0 で終了"
else
  expect_in "$out" "見つかりません" "pkgwhere: 見つからなければ非0で、そう出す"
fi

echo "== 8) dotfiles-help が用途ごとに分けて出し、端末の幅で説明を切るか"
run_help() { # 引数は env に渡す追加の環境変数
  env -i HOME="$FAKE_HOME" PATH="/usr/bin:/bin" "$@" "$DOTFILES_DIR/home/.local/bin/dotfiles-help" </dev/null 2>&1
}
out=$(run_help) || ng "dotfiles-help が非0で終了"
expect_in "$out" "調べる・片付ける" "dotfiles-help: 用途ごとの見出しを出す"
expect_in "$out" "diskreport" "dotfiles-help: 見出しの下にコマンドを出す"
expect_not_in "$out" "office-open" "dotfiles-help: 共通実体は出さない"
expect_in "$out" "読み取り専用。何も消さない)" "dotfiles-help: 括弧の中の「。」で説明を切らない"
expect_not_in "$out" $'\e[' "dotfiles-help: パイプでは色を付けない"
if ! grep -qi microsoft /proc/version 2>/dev/null; then
  expect_in "$out" "WSL でだけ使う: " "dotfiles-help: WSL 以外では WSL 専用のコマンドを名前だけにする"
  expect_not_in "$out" "仮想ディスク" "dotfiles-help: WSL 以外では WSL 専用のコマンドの説明を出さない"
fi
out=$(run_help WSL_DISTRO_NAME=test) || ng "dotfiles-help が非0で終了(WSL)"
expect_in "$out" "仮想ディスク" "dotfiles-help: WSL では WSL 専用のコマンドも説明つきで出す"
out=$(env -i HOME="$FAKE_HOME" PATH="/usr/bin:/bin" "$DOTFILES_DIR/home/.local/bin/dotfiles-help" cdgr 2>&1) ||
  ng "dotfiles-help cdgr が非0で終了"
expect_in "$out" "git リポジトリのルートへ移動する" "dotfiles-help <関数名>: シェル関数のコメントを出す"
if command -v python3 >/dev/null 2>&1; then
  # 幅 60 の疑似端末で動かし、どの行も 60 桁に収まり、色が付くかを見る(桁は East Asian Width で数える)
  out=$(
    python3 -I - "$DOTFILES_DIR/home/.local/bin/dotfiles-help" <<'PY'
import fcntl, os, pty, re, struct, sys, termios, unicodedata
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 60, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ.pop("NO_COLOR", None)
    os.execv(sys.argv[1], [sys.argv[1]])
data = b""
while True:
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    data += chunk
os.waitpid(pid, 0)
text = data.decode("utf-8", "replace")
colored = "\x1b[" in text
plain = re.sub(r"\x1b\[[0-9;]*m", "", text).replace("\r", "")
width = max(sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in line) for line in plain.split("\n"))
print(f"colored={colored} width={width} ellipsis={'…' in plain}")
PY
  ) || ng "疑似端末での dotfiles-help の実行に失敗"
  expect_in "$out" "colored=True" "dotfiles-help: 端末では色を付ける"
  expect_in "$out" "ellipsis=True" "dotfiles-help: 幅に収まらない説明を … で切る"
  if [[ $out =~ width=([0-9]+) ]] && [ "${BASH_REMATCH[1]}" -le 60 ]; then
    ok "dotfiles-help: どの行も端末の幅(60 桁)に収まる"
  else
    ng "dotfiles-help: 端末の幅を超える行がある($out)"
  fi
else
  echo "  skip: python3 が無いので疑似端末での確認を飛ばす"
fi

echo "== 9) aidata が AI ツールのプロファイルをフォルダの形で見つけ、数えるか"
AI_TEST=$WORK_DIR/aidata
AH=$AI_TEST/home
mk_claude() { # $1: プロファイルのフォルダ, $2: 会話の記録の大きさ(バイト)
  mkdir -p "$1/projects/-work-p1" "$1/file-history"
  head -c "$2" /dev/zero >"$1/projects/-work-p1/s1.jsonl"
  : >"$1/projects/-work-p1/s2.jsonl"
  : >"$1/history.jsonl"
}
mk_claude "$AH/.claude" 1200000
touch -t 202001010000 "$AH/.claude/projects/-work-p1/s1.jsonl"
mkdir -p "$AH/.claude/jobs"
head -c 1100000 /dev/zero >"$AH/.claude/jobs/state"
: >"$AH/.claude.json"
mk_claude "$AH/.claude-work" 1000
: >"$AH/.claude-work/.claude.json"
mk_claude "$AH/.ccs/instances/team" 1000
mk_claude "$AI_TEST/elsewhere/claude-x" 1000
mkdir -p "$AH/.codex-alt/sessions/2026/03/04" "$AH/.config/herdr/sessions" "$AH/.gemini/config/projects" \
  "$AH/.gemini/config/plugins" "$AH/notes"
: >"$AH/.codex-alt/sessions/2026/03/04/rollout-2026-03-04T00-00-00-x.jsonl"
: >"$AH/.config/herdr/config.toml"
head -c 3000 /dev/zero >"$AH/notes/a.txt"
mkdir -p "$AH/.cache/codex-runtimes/codex-primary-runtime" "$AH/.cache/codex-runtimes/codex-primary-runtime.previous"
head -c 2200000 /dev/zero >"$AH/.cache/codex-runtimes/codex-primary-runtime/bin"
head -c 1200000 /dev/zero >"$AH/.cache/codex-runtimes/codex-primary-runtime.previous/bin"
run_aidata() {
  env -i HOME="$AH" PATH="/usr/bin:/bin" DOTFILES_AI_DIRS="$AI_TEST/elsewhere/claude-x" \
    "$DOTFILES_DIR/home/.local/bin/aidata" "$@" </dev/null 2>&1
}
out=$(run_aidata "$AH/notes") || ng "aidata が非0で終了"
expect_line "$out" '^ +[0-9.]+[KMG] +[0-9.]+[KMG]  Claude Code  ~/\.claude$' "aidata: 既定のプロファイル ~/.claude を出す"
expect_line "$out" 'Claude Code  ~/\.claude-work$' "aidata: 隠しフォルダの別のプロファイルを形で見つける"
expect_line "$out" 'Claude Code  ~/\.ccs/instances/team$' "aidata: 3 段下のプロファイルも見つける"
expect_in "$out" "elsewhere/claude-x" "aidata: DOTFILES_AI_DIRS のプロファイルも数える"
expect_line "$out" 'Codex  ~/\.codex-alt$' "aidata: sessions/<年> を持つフォルダを Codex と見分ける"
expect_line "$out" '指定したフォルダ  ~/notes$' "aidata: 引数のフォルダも数える"
expect_line "$out" 'Codex アプリのランタイム  ~/\.cache/codex-runtimes$' "aidata: Codex アプリのランタイムの置き場を出す"
expect_line "$out" '^ +[0-9.]+M  codex-primary-runtime\.previous$' "aidata: ランタイムの直下を1行ずつ出す(更新前の控えが分かる)"
expect_not_in "$out" "herdr" "aidata: sessions/ があるだけのフォルダを Codex とみなさない"
expect_not_in "$out" ".gemini/config" "aidata: projects/ があるだけのフォルダを Claude Code とみなさない"
expect_line "$out" '^ +[0-9.]+M  projects +会話の記録 2 件\(30 日より前 1 件・[0-9.]+M\)$' "aidata: 会話の件数と 30 日より前の分を出す"
expect_line "$out" '^ +[0-9.]+M  jobs +バックグラウンドのセッションの状態' "aidata: 中身に公式の説明を添える"
expect_in "$out" "30 日より前の会話が残っている(~/.claude 1 件)" "aidata: 古い会話が残っているプロファイルをメモに出す"
expect_not_in "$out" "$AH" "aidata: \$HOME は ~ にして出す"
expect_not_in "$out" $'\e[' "aidata: パイプでは色を付けない"
out=$(env -i HOME="$AI_TEST/empty" PATH="/usr/bin:/bin" "$DOTFILES_DIR/home/.local/bin/aidata" 2>&1) ||
  ng "aidata が非0で終了(何も無いとき)"
expect_in "$out" "見つかりませんでした" "aidata: 何も無ければそう出す"
if ! grep -qi microsoft /proc/version 2>/dev/null; then
  expect_not_in "$(run_aidata)" "(Windows)" "aidata: WSL 以外では Windows 側を数えない"
fi
# WSL の Windows 側: 偽の powershell.exe が返す行の表示と、渡したスクリプトの形を確かめる
mkdir -p "$AI_TEST/bin"
cat >"$AI_TEST/bin/powershell.exe" <<'EOF'
#!/bin/sh
printf '%s' "$4" >"$(dirname "$0")/ps-script.txt"
if [ -n "${FAKE_PS_CUT:-}" ]; then
  printf 'D\tclaude\t%%USERPROFILE%%\\.claude\r\n#cut\r\n#done\r\n'
  exit 0
fi
awk '{ gsub(/\|/, "\t"); printf "%s\r\n", $0 }' <<'OUT'
D|claude|%USERPROFILE%\.claude
E|2048|projects|5|2|1024
E|1100|jobs|-|-|-
E|4|%USERPROFILE%\.claude.json|-|-|-
D|claude-app|%APPDATA%\Claude
E|3145728|vm_bundles|-|-|-
D|codex-runtime|%USERPROFILE%\.cache\codex-runtimes
E|1740800|codex-primary-runtime|-|-|-
E|1536000|codex-primary-runtime.previous|-|-|-
T|ollama|1048576|%USERPROFILE%\.ollama\models
#done
OUT
EOF
chmod +x "$AI_TEST/bin/powershell.exe"
run_aidata_wsl() { # 引数は env に渡す追加の環境変数
  env -i HOME="$AI_TEST/empty" PATH="$AI_TEST/bin:/usr/bin:/bin" WSL_DISTRO_NAME=test "$@" \
    "$DOTFILES_DIR/home/.local/bin/aidata" </dev/null 2>&1
}
out=$(run_aidata_wsl) || ng "aidata が非0で終了(WSL)"
expect_in "$out" 'Claude アプリ(Windows)  %APPDATA%\Claude' "aidata: WSL では Windows 側も (Windows) を付けて一覧に出す"
expect_line "$out" '^ +2\.0M  projects +会話の記録 5 件\(30 日より前 2 件・1\.0M\)$' "aidata: Windows 側の件数も同じ形で出す"
expect_line "$out" '^ +3\.0G  vm_bundles +Cowork の仮想マシン' "aidata: Windows 側の中身にも説明を添える"
expect_in "$out" 'Ollama のモデル(Windows)' "aidata: Windows 側の合計だけのものも出す"
expect_in "$out" 'Codex アプリのランタイム(Windows)  %USERPROFILE%\.cache\codex-runtimes' "aidata: Windows 側の Codex アプリのランタイムも出す"
expect_line "$out" '^ +1\.5G  codex-primary-runtime\.previous$' "aidata: Windows 側もランタイムの直下を1行ずつ出す"
expect_in "$out" '30 日より前の会話が残っている(%USERPROFILE%\.claude 2 件)' "aidata: Windows 側の古い会話もメモに出す"
script=$(cat "$AI_TEST/bin/ps-script.txt" 2>/dev/null || true)
if [ -n "$script" ] && ! grep -q '"' <<<"$script" && ! grep -q '__[A-Z]*__' <<<"$script"; then
  ok "aidata: PowerShell には ' だけを使い、上限時間と日数を埋めたスクリプトを渡す"
else
  ng "aidata: PowerShell に渡すスクリプトに \" か埋め忘れがある"
fi
out=$(run_aidata_wsl FAKE_PS_CUT=1) || ng "aidata が非0で終了(WSL・打ち切り)"
expect_in "$out" "上限時間(100 秒)で打ち切った" "aidata: Windows 側を打ち切ったことを出す"
if command -v pwsh >/dev/null 2>&1; then
  # 本物の PowerShell(7)で Windows 側のスクリプトを動かし、架空のユーザーフォルダのプロファイルを見つけるか
  WH=$AI_TEST/winhome
  mk_claude "$WH/.claude" 1000
  mk_claude "$WH/.claude-work" 1000
  mk_claude "$WH/.ccs/instances/team" 1000
  mkdir -p "$WH/.codex/sessions/2026/01/02" "$WH/.config/herdr/sessions" "$WH/AppData/Roaming/Claude/vm_bundles" \
    "$WH/AppData/Local"
  : >"$WH/.codex/sessions/2026/01/02/rollout-2026-01-02T00-00-00-x.jsonl"
  : >"$WH/.config/herdr/config.toml"
  mkdir -p "$AI_TEST/pwbin"
  cat >"$AI_TEST/pwbin/powershell.exe" <<EOF
#!/bin/sh
USERPROFILE="$WH" APPDATA="$WH/AppData/Roaming" LOCALAPPDATA="$WH/AppData/Local" POWERSHELL_TELEMETRY_OPTOUT=1 \\
  exec "$(command -v pwsh)" -NoProfile -NonInteractive -Command "\$4"
EOF
  chmod +x "$AI_TEST/pwbin/powershell.exe"
  out=$(env -i HOME="$AI_TEST/empty" PATH="$AI_TEST/pwbin:/usr/bin:/bin" WSL_DISTRO_NAME=test \
    "$DOTFILES_DIR/home/.local/bin/aidata" </dev/null 2>&1) || ng "aidata が非0で終了(pwsh)"
  expect_not_in "$out" "数えられなかった" "aidata(pwsh): Windows 側のスクリプトが最後まで動く"
  expect_line "$out" 'Claude Code\(Windows\)  %USERPROFILE%[/\\]\.claude$' "aidata(pwsh): Windows 側の既定のプロファイルを出す"
  expect_line "$out" 'Claude Code\(Windows\)  %USERPROFILE%[/\\]\.claude-work$' "aidata(pwsh): Windows 側の別のプロファイルを形で見つける"
  expect_line "$out" 'Claude Code\(Windows\)  %USERPROFILE%[/\\]\.ccs[/\\]instances[/\\]team$' "aidata(pwsh): Windows 側の 3 段下のプロファイルも見つける"
  expect_line "$out" 'Codex\(Windows\)  %USERPROFILE%[/\\]\.codex$' "aidata(pwsh): Windows 側の Codex を出す"
  expect_line "$out" 'Claude アプリ\(Windows\)  %APPDATA%[/\\]Claude$' "aidata(pwsh): Windows 側の Claude アプリを出す"
  expect_not_in "$out" "herdr" "aidata(pwsh): sessions/ があるだけのフォルダを Codex とみなさない"
  expect_not_in "$out" "$WH" "aidata(pwsh): ユーザーフォルダを %USERPROFILE% にして出す"
else
  echo "  skip: pwsh が無いので、Windows 側のスクリプトを本物の PowerShell で動かす確認を飛ばす"
fi

echo ""
echo "結果: ok=$pass NG=$fail"
[ "$fail" -eq 0 ] || exit 1
echo "すべてのテストに合格しました。"
