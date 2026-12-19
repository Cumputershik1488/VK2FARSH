#!/bin/sh
# OpenSSL 1.1.1w для iOS, по срезу на каждую архитектуру.
#
#     sh tools/build-openssl.sh
#
# Собирается своя криптография, а не берётся системная, по одной причине:
# api.vk.ru согласовывает TLS 1.3, а Secure Transport на iOS 5 не умеет даже
# TLS 1.2 — из коробки там TLS 1.0 и шифры на SHA-1, которых сервер VK
# не принимает вовсе. Рукопожатие обрывается до первого байта, и приложение
# на «пятёрке» просто не соединяется. Подробности — в
# src/Core/Transport/VKTls.h и в README.
#
# Результат кладётся в $SSL_OUT/<срез>/openssl, откуда его и берёт Makefile.
set -e

THEOS="${THEOS:-$HOME/theos}"
IOS_SDK="${IOS_SDK:-$THEOS/sdks/iPhoneOS9.3.sdk}"
TOOLCHAIN_BIN="${TOOLCHAIN_BIN:-$THEOS/toolchain/linux/iphone/bin}"

IOS_ARCHS="${IOS_ARCHS:-armv7 arm64}"

# Граница у срезов разная, и это не небрежность.
#
# armv7 — 5.0: ровно та, что у приложения. Библиотека, собранная выше,
# не даст ему запуститься на iPhone 4.
#
# arm64 — 7.0: раньше этой версии 64-разрядных iPhone не существовало вовсе
# (первый — 5s, вышел с iOS 7). Просить у компоновщика arm64 с границей 5.0
# бессмысленно: такой системы не было.
ARMV7_MIN="${ARMV7_MIN:-5.0}"
ARM64_MIN="${ARM64_MIN:-7.0}"

OPENSSL_VERSION="${OPENSSL_VERSION:-1.1.1w}"

WORK="${WORK:-$HOME/vk2u}"
DL_DIR="$WORK/dl"
BUILD_DIR="$WORK/build"
SSL_OUT="${SSL_OUT:-$WORK/out}"

die() { echo "ОШИБКА: $*" >&2; exit 1; }

[ -d "$THEOS" ]               || die "нет $THEOS — сначала tools/setup.sh"
[ -x "$TOOLCHAIN_BIN/clang" ] || die "нет $TOOLCHAIN_BIN/clang"
[ -d "$IOS_SDK" ]             || die "нет $IOS_SDK — сначала tools/setup.sh"

mkdir -p "$DL_DIR" "$BUILD_DIR"
tarball="$DL_DIR/openssl-$OPENSSL_VERSION.tar.gz"

if [ ! -f "$tarball" ] || ! gzip -t "$tarball" 2>/dev/null; then
	echo "== Качаю OpenSSL $OPENSSL_VERSION =="
	rm -f "$tarball"
	curl -fL --retry 3 -o "$tarball" \
		"https://github.com/openssl/openssl/releases/download/OpenSSL_$(echo $OPENSSL_VERSION | tr . _)/openssl-$OPENSSL_VERSION.tar.gz" ||
	curl -fL --retry 3 -o "$tarball" \
		"https://www.openssl.org/source/openssl-$OPENSSL_VERSION.tar.gz"
	gzip -t "$tarball" || die "архив OpenSSL повреждён"
fi

# Правки к порождённому Makefile — две, и обе обязательны.
#
# 1. AR и RANLIB. Системные собраны под ELF и с форматом Mach-O не работают.
#
# 2. CNF_CFLAGS. Цели ios-cross и ios64-cross рассчитаны на Xcode
#    и дописывают в флаги вот это:
#
#      -arch armv7 -mios-version-min=5.0.0 -fno-common \
#      -isysroot $(CROSS_TOP)/SDKs/$(CROSS_SDK)
#
#    Обе переменные Configure ждёт из окружения и до make не доносит, так что
#    путь превращается в «-isysroot /SDKs/» и перекрывает наш, правильный:
#    сборка встаёт на первом же #include <stdio.h>. Оставляем от строки
#    только -fno-common: срез и граница приходят из -target
#    и -miphoneos-version-min в CC.
# обёртка ar из Theos зовёт ranlib с префиксом aarch64-apple-darwin14-, которого
# нет в сборках тулчейна без него; llvm-ar с llvm-ranlib работают везде
if [ -x "$TOOLCHAIN_BIN/llvm-ar" ] && [ -x "$TOOLCHAIN_BIN/llvm-ranlib" ]; then
	AR_BIN="$TOOLCHAIN_BIN/llvm-ar"
	RANLIB_BIN="$TOOLCHAIN_BIN/llvm-ranlib"
else
	AR_BIN="$TOOLCHAIN_BIN/ar"
	RANLIB_BIN="$TOOLCHAIN_BIN/ranlib"
fi

fix_makefile() {
	sed -i \
		-e "s|^AR=.*|AR=$AR_BIN|" \
		-e "s|^RANLIB=.*|RANLIB=$RANLIB_BIN|" \
		-e "s|^CNF_CFLAGS=.*|CNF_CFLAGS=-fno-common|" \
		Makefile
}

for arch in $IOS_ARCHS; do
	# Цели в 1.1.1 разные для 32 и 64 бит: у них отличается модель данных
	# (ILP32 против LP64), и от этого зависит выбор реализации длинной
	# арифметики — самой горячей части всей библиотеки.
	case "$arch" in
		armv7) target=ios-cross;   min="$ARMV7_MIN" ;;
		arm64) target=ios64-cross; min="$ARM64_MIN" ;;
		*)     die "неизвестный срез $arch" ;;
	esac

	triple="$arch-apple-ios$min"
	src="$BUILD_DIR/openssl-$arch"
	prefix="$SSL_OUT/$arch/openssl"

	echo
	echo "=============================================================="
	echo "  OpenSSL $OPENSSL_VERSION -> $arch ($triple, $target)"
	echo "=============================================================="

	rm -rf "$src"
	tar xzf "$tarball" -C "$BUILD_DIR"
	mv "$BUILD_DIR/openssl-$OPENSSL_VERSION" "$src"
	cd "$src"

	# CC передаётся целиком, вместе с тройкой и SDK: цели ios*-cross
	# рассчитаны на Xcode, который сам знает, где что лежит.
	#
	# Ключи:
	#   no-shared      статикой — разделяемых библиотек в приложении iOS быть
	#                  не может;
	#   no-dso         динамическая загрузка модулей не нужна и не работает;
	#   no-async       механизм асинхронных заданий использует контексты
	#                  выполнения, на iOS от него одни неприятности;
	#   no-ui-console  консольный ввод пароля на телефоне бессмыслен.
	CC="$TOOLCHAIN_BIN/clang -target $triple -isysroot $IOS_SDK -miphoneos-version-min=$min" \
	CROSS_COMPILE="" \
	./Configure "$target" \
		no-shared no-dso no-tests no-async no-engine no-ui-console \
		no-comp no-ssl3 no-weak-ssl-ciphers \
		--prefix="$prefix" --openssldir="$prefix/ssl" > "$WORK/openssl-$arch-configure.log" 2>&1 ||
		{ tail -20 "$WORK/openssl-$arch-configure.log"; die "Configure ($arch)"; }

	fix_makefile

	echo "-- собираю (лог: $WORK/openssl-$arch-make.log)"
	if ! make -j"$(nproc)" build_libs > "$WORK/openssl-$arch-make.log" 2>&1; then
		# Ассемблерные вставки — самая частая причина отказа при сборке
		# чужим тулчейном. Без них AES на arm64 теряет аппаратное ускорение,
		# поэтому сначала пробуем с ними и только потом отступаем.
		echo "-- не собралось с ассемблером, повторяю с no-asm"
		make clean > /dev/null 2>&1 || true
		CC="$TOOLCHAIN_BIN/clang -target $triple -isysroot $IOS_SDK -miphoneos-version-min=$min" \
		./Configure "$target" no-asm \
			no-shared no-dso no-tests no-async no-engine no-ui-console \
			no-comp no-ssl3 no-weak-ssl-ciphers \
			--prefix="$prefix" --openssldir="$prefix/ssl" >> "$WORK/openssl-$arch-configure.log" 2>&1
		fix_makefile
		make -j"$(nproc)" build_libs > "$WORK/openssl-$arch-make.log" 2>&1 ||
			{ tail -30 "$WORK/openssl-$arch-make.log"; die "make ($arch)"; }
	fi

	mkdir -p "$prefix/lib" "$prefix/include"
	cp libcrypto.a libssl.a "$prefix/lib/"
	rm -rf "$prefix/include/openssl"
	cp -r include/openssl "$prefix/include/openssl"

	echo "-- готово: $prefix"

	# Нижняя граница проверяется прямо в собранном файле, и это не
	# перестраховка: ровно здесь Configure и пытался подсунуть свою.
	minver=$("$TOOLCHAIN_BIN/otool" -l "$prefix/lib/libssl.a" 2>/dev/null |
	         grep -A2 -E 'LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION' |
	         grep -m1 -E '^ *(version|minos)' | awk '{print $2}')
	echo "-- нижняя граница в библиотеке: ${minver:-не определилась}"
	if [ -n "$minver" ] && [ "$minver" != "$min" ]; then
		die "в библиотеке граница $minver, а должна быть $min"
	fi
done

echo
echo "OpenSSL $OPENSSL_VERSION собран для: $IOS_ARCHS"
echo "Путь для Makefile:  SSL_OUT=$SSL_OUT"
