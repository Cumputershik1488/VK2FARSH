#!/bin/sh
# Установка всего нужного и сборка VK2U на Fedora — одной командой, без WSL.
#
#     sh tools/setup-fedora.sh              # поставить всё и собрать .ipa
#     sh tools/setup-fedora.sh --both       # то же, но ещё и отладочную сборку
#     sh tools/setup-fedora.sh --no-build   # только поставить, не собирать
#
# От tools/setup.sh (Ubuntu, Debian, WSL) отличается только первым шагом:
# пакеты ставятся через dnf, и называются они иначе. Всё остальное — Theos,
# SDK, заплатки к нему, OpenSSL, значки — делает тот же setup.sh: он сначала
# проверяет, есть ли нужные программы, и если все на месте, до apt не доходит.
# Держать второй такой же скрипт значило бы однажды развести их.
#
# Запускать повторно безопасно: каждый шаг проверяет, не сделан ли он уже.
set -e

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")

THEOS="${THEOS:-$HOME/theos}"
export THEOS

say()  { echo; echo "== $* =="; }
warn() { echo "ВНИМАНИЕ: $*" >&2; }
die()  { echo "ОШИБКА: $*" >&2; exit 1; }

build=release
for arg in "$@"; do
	case "$arg" in
		--no-build) build=none ;;
		--both)     build=both ;;
		-h|--help)  sed -n '2,6p' "$0"; exit 0 ;;
		*)          die "непонятный ключ: $arg (есть --both, --no-build)" ;;
	esac
done

# --- 0. Та ли это система ----------------------------------------------------

if [ ! -f /etc/fedora-release ]; then
	warn "похоже, это не Fedora. Для Ubuntu, Debian и WSL есть tools/setup.sh."
	command -v dnf > /dev/null 2>&1 || die "нет dnf — этот скрипт только для Fedora"
fi

# Готовый тулчейн Theos для Linux собран только под x86_64. На ARM (например,
# Fedora Asahi на Mac) его компилятор просто не запустится.
case "$(uname -m)" in
	x86_64) ;;
	*) die "нужен компьютер x86_64 (Intel или AMD), а здесь $(uname -m): тулчейн Theos под другие не собран" ;;
esac

# --- 1. Пакеты Fedora --------------------------------------------------------
#
# Имена здесь отличаются от Ubuntu, и в двух местах это важно:
#
#   perl — полный, а не perl-interpreter. Минимальный Perl в Fedora идёт без
#   половины стандартных модулей (FindBin, IPC::Cmd, File::Compare), а без них
#   не работает ни Theos, ни Configure у OpenSSL — и ругается он на это
#   невнятно, уже на середине сборки.
#
#   dpkg — ради dpkg-deb: им упаковывается .deb. В Fedora отдельного
#   dpkg-dev нет, программа лежит в самом dpkg.

say "Пакеты Fedora"

packages="git curl perl make python3 zip unzip dpkg xz gzip tar findutils which binutils rsync"

missing=""
for package in $packages; do
	rpm -q "$package" > /dev/null 2>&1 || missing="$missing $package"
done

if [ -n "$missing" ]; then
	echo "Не хватает:$missing"
	echo "Ставлю через dnf (спросит пароль)…"
	sudo dnf install -y $missing
else
	echo "всё на месте"
fi

command -v dpkg-deb > /dev/null 2>&1 || die "после установки нет dpkg-deb — поставьте пакет dpkg вручную"

# --- 2. Тулчейн, SDK, заплатки, OpenSSL, значки — общим скриптом -------------

# Если общий скрипт споткнётся, чаще всего виноват тулчейн: он собран не под
# Fedora и может не найти какую-нибудь библиотеку. Тогда разбираемся здесь
# и говорим, что поставить, — сам setup.sh про Fedora ничего не знает.
diagnose_toolchain() {
	bin="$THEOS/toolchain/linux/iphone/bin"
	[ -d "$bin" ] || return 0

	say "Проверяю тулчейн"

	broken=""
	for tool in clang ld ldid; do
		[ -x "$bin/$tool" ] || continue
		lost=$(ldd "$bin/$tool" 2>/dev/null | awk '/not found/ { print $1 }')
		[ -n "$lost" ] && broken="$broken $lost"
	done

	if [ -z "$broken" ]; then
		echo "библиотек хватает"
		return 0
	fi

	echo "Программам тулчейна не хватает библиотек:"
	for lib in $(echo "$broken" | tr ' ' '\n' | sort -u); do
		echo "  $lib"
	done

	cat <<EOF

Что с этим делать:
  * libtinfo.so.5 или libncurses.so.5 — поставьте совместимые старые версии:
        sudo dnf install ncurses-compat-libs
    (в самых новых Fedora пакета может уже не быть — тогда подойдёт ссылка
    на новую версию: sudo ln -s /usr/lib64/libtinfo.so.6 /usr/lib64/libtinfo.so.5)
  * для любой другой библиотеки узнайте, в каком она пакете:
        dnf provides '*/ИМЯ_БИБЛИОТЕКИ'
    и поставьте его через sudo dnf install.

Потом просто запустите этот скрипт ещё раз.
EOF
	return 1
}

if ! sh "$here/setup.sh"; then
	diagnose_toolchain || true
	die "установка не закончилась — см. сообщения выше"
fi

diagnose_toolchain || die "тулчейн не запускается — см. выше, что поставить"

# --- 3. Сборка ---------------------------------------------------------------

cd "$root"

case "$build" in
	none)
		cat <<EOF

==============================================================
  Всё поставлено. Собрать приложение:

      cd $root
      make ipa FINALPACKAGE=1
==============================================================
EOF
		exit 0
		;;
	both)
		say "Собираю обычную и отладочную версии"
		bash tools/build-both.sh
		;;
	release)
		say "Собираю"
		make ipa FINALPACKAGE=1
		;;
esac

[ -f "$root/packages/VK2U.ipa" ] || die "сборка закончилась, а packages/VK2U.ipa нет — см. сообщения выше"

cat <<EOF

==============================================================
  Готово:

$(ls -1 "$root"/packages/*.ipa | sed 's/^/      /')

  Открыть папку в файловом менеджере:

      xdg-open $root/packages
==============================================================
EOF
