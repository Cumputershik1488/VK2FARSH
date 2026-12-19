export THEOS ?= $(HOME)/theos

# OpenSSL по срезу на архитектуру — своя криптография, а не системная.
#
# Причина та же, что у «Ловит», но беда острее: нижняя граница здесь 5.0,
# а Secure Transport на iOS 5 не умеет ни TLS 1.2, ни AES-GCM, ни SNI
# в том виде, в каком их спрашивает VK. Сервер api.vk.ru согласовывает
# TLS 1.3 и на 1.0 не отвечает вовсе — рукопожатие обрывается до первого
# байта. Подробности в src/Core/Transport/VKTls.h.
#
# Путь ищется в трёх местах: свой, соседский от «Ловит», соседский от
# «АльтерВито». Порядок такой, потому что у постороннего разработчика
# соседей нет вовсе, а `?=` позволяет задать путь и вручную.
SSL_OUT ?= $(firstword $(wildcard $(HOME)/vk2u/out $(HOME)/lovit/out $(HOME)/altervito/out) $(HOME)/vk2u/out)

# 9.3 — последний SDK, где ещё живы заголовки эпохи iOS 5 и есть срез armv7.
#
# Нижняя граница 5.0, и из неё следует весь стиль кода:
#   нет UICollectionView (iOS 6) — сетки собираются руками;
#   нет Autolayout (iOS 6) — только фреймы и autoresizingMask;
#   нет UIRefreshControl (iOS 6) — обновление своё;
#   нет подстрочной записи obj[key] (iOS 6) — только objectForKey:;
#   нет NSAttributedString в UILabel (iOS 6) — разметка рисуется сама.
# Что из этого чем заменено, написано в README, раздел «Замечания по iOS 5».
TARGET := iphone:9.3:5.0

# armv7 покрывает всё от iPhone 3GS до iPhone 5; arm64 — всё, что новее.
ARCHS := armv7 arm64

# dpkg-deb отказывается паковать каталог с правами 777, а именно их выдаёт
# диску Windows подсистема WSL — chmod там ничего не меняет. Поэтому дерево,
# из которого собирается пакет, складывается в файловую систему Linux.
export THEOS_STAGING_DIR ?= /tmp/theos-vk2u/_

# Номер сборки — на каждую упаковку новый.
#
# Версия у приложения одна и та же от сборки к сборке, и установщик вправе
# счесть, что ставить нечего. Скрипт увеличивает CFBundleVersion в Info.plist
# и Version в control. Вызов идёт через $(shell) и стоит до common.mk
# намеренно: control разбирается на чтении makefile, и правило, меняющее
# файл, опоздало бы ровно на один запуск.
#
# VK2U_NO_BUMP=1 — не поднимать, а взять нынешний. Так упаковывается
# отладочная сборка: она идёт вторым заходом сразу за обычной (см.
# tools/build-both.sh), и это та же самая сборка, только с другим флагом
# компиляции. Поднимать на ней номер значило бы выдавать одно за два:
# у обычной 1.0.56, у отладочной 1.0.57, а номера обычной растут через
# один, потому что чётные съедает отладка.
ifneq ($(filter package ipa,$(MAKECMDGOALS)),)
BUILD_NUMBER := $(shell python3 $(CURDIR)/tools/bump-build.py \
                        $(if $(VK2U_NO_BUMP),--current))
$(info Сборка $(BUILD_NUMBER))
endif

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = VK2U

VK2U_FILES = $(shell find src -name '*.m') $(shell find src -name '*.c')

VK2U_CFLAGS  = -Wall -Wno-deprecated-declarations
VK2U_CFLAGS += $(addprefix -I,$(shell find src -type d))
VK2U_CFLAGS += -I$(SSL_OUT)/$(THEOS_CURRENT_ARCH)/openssl/include
VK2U_CFLAGS += -fvisibility=hidden

# Отличие отладочной сборки от обычной: только этот флаг. Его ставит
# tools/build-both.sh, собирающий обе версии рядом (см. комментарий там).
VK2U_CFLAGS += $(DEBUG_FLAGS)

# Флаги ниже — только для Objective-C: на чистом C префиксный заголовок
# с Foundation не соберётся.
VK2U_OBJCFLAGS  = -fobjc-arc
VK2U_OBJCFLAGS += -include src/VKPrefix.h
VK2U_OBJCFLAGS += -include src/VKLog.h

# Security — Keychain: в нём лежит токен доступа (src/Core/Storage/VKKeychain.m).
# MediaPlayer — MPMoviePlayerViewController: единственный на iOS 5, кто играет
# видео без своего разбора контейнера.
# AVFoundation/AudioToolbox — проигрывание музыки (AVAudioPlayer) и режим
# звука: без явного режима плеер молчит при выключенном звонке.
VK2U_FRAMEWORKS = UIKit CoreGraphics QuartzCore Security CFNetwork MediaPlayer
VK2U_FRAMEWORKS += AVFoundation AudioToolbox

# CoreMedia и CoreVideo — ради кадров камеры на экране входа: буфер кадра
# (CMSampleBuffer) и его пиксели (CVPixelBuffer) живут именно там.
# Вход в приложение идёт сканированием QR-кода, и другого способа получить
# кадры на iOS 5 нет — системное распознавание появилось только в iOS 7.
VK2U_FRAMEWORKS += CoreMedia CoreVideo

# QuickLook — просмотр скачанных документов: pdf, тексты, таблицы
# и всё остальное, что система умеет показывать сама (см. VKQuickLook.h).
VK2U_FRAMEWORKS += QuickLook

# CoreText — ради ссылок в тексте записи: раскрасить кусок строки и поймать
# нажатие по нему UILabel не умеет (см. VKLinkedTextView.h).
VK2U_FRAMEWORKS += CoreText

# OpenSSL — статикой, отдельными файлами, а не через -l: так виднее, что
# именно линкуется, и не нужен -L с надеждой на порядок поиска.
VK2U_LDFLAGS  = $(SSL_OUT)/$(THEOS_CURRENT_ARCH)/openssl/lib/libssl.a
VK2U_LDFLAGS += $(SSL_OUT)/$(THEOS_CURRENT_ARCH)/openssl/lib/libcrypto.a

# NSObject ищем по всем библиотекам, а не в той, где он лежит сегодня.
#
# Для границы 5.0 это не тонкость, а условие запуска: в iOS 5 класс NSObject
# живёт в CoreFoundation и переезжает в libobjc только в шестёрке. SDK 9.3
# объявляет его в libobjc, компоновщик записывает источником её, а dyld при
# двухуровневом пространстве имён ищет символ ровно в названной библиотеке —
# и на iPhone 4 с iOS 5 не находит, снимая приложение до main:
#
#   Symbol not found: _OBJC_CLASS_$_NSObject
#   Expected in: /usr/lib/libobjc.A.dylib
#
# tools/patch-sdk.sh снимает запись из libobjc.tbd, а -U ниже разрешает
# символу остаться неразрешённым: такие dyld ищет во всём, что загружено.
VK2U_LDFLAGS += -Wl,-U,_OBJC_CLASS_\$$_NSObject
VK2U_LDFLAGS += -Wl,-U,_OBJC_METACLASS_\$$_NSObject

# Классы URL-загрузки — та же ловушка, но переезд обратный: в SDK 9.3 они
# объявлены в CFNetwork, а на iOS 5–7 лежат в Foundation. Своего HTTP нам
# хватает (src/Core/Transport/VKHttp.m), но NSURLRequest и NSHTTPURLResponse
# используются как типы, и компоновщик привязывает их к CFNetwork.
VK2U_LDFLAGS += -Wl,-U,_OBJC_CLASS_\$$_NSURLConnection
VK2U_LDFLAGS += -Wl,-U,_OBJC_METACLASS_\$$_NSURLConnection
VK2U_LDFLAGS += -Wl,-U,_OBJC_CLASS_\$$_NSMutableURLRequest
VK2U_LDFLAGS += -Wl,-U,_OBJC_METACLASS_\$$_NSMutableURLRequest
VK2U_LDFLAGS += -Wl,-U,_OBJC_CLASS_\$$_NSHTTPURLResponse
VK2U_LDFLAGS += -Wl,-U,_OBJC_METACLASS_\$$_NSHTTPURLResponse
VK2U_LDFLAGS += -Wl,-U,_OBJC_CLASS_\$$_NSURLCredential
VK2U_LDFLAGS += -Wl,-U,_OBJC_METACLASS_\$$_NSURLCredential

# Подпись — с двумя сводками, как у самой Apple для старых iOS.
#
#   -Cadhoc  признак «подпись сама себе удостоверение» — то, чем она и является;
#   -Hsha1   основная сводка — SHA-1. iOS 5–10 читают только основную,
#            и SHA-256 на её месте iOS 8 не понимает: процесс просто
#            не заводится, без записи в журнале;
#   -Hsha256 дополнительная сводка — SHA-256. С iOS 11 система и джейлбрейки
#            (AppSync, доверенный кеш) сверяют именно её, и без неё
#            на iOS 12 приложение снималось при запуске. Старые системы
#            дополнительную сводку не читают вовсе: для них подпись
#            остаётся прежней. Так же подписывает Xcode, когда нижняя
#            граница ниже iOS 11;
#   -I…      имя, совпадающее с CFBundleIdentifier, — по нему система сверяет
#            подпись со связкой;
#   -S<файл> права из entitlements.plist. Пустой -S давал подпись вообще без
#            прав, и приложение не получало своей группы в связке ключей:
#            SecItemAdd отказывал, токен на деле не сохранялся, а вход слетал
#            при следующем запуске.
# Идентификатор в подписи — тот же, что в Info.plist и в правах. Отладочная
# сборка подставляет свой (см. tools/build-both.sh): при расхождении система
# не даёт приложению его же связку ключей, и вход слетает при каждом запуске.
BUNDLE_ID ?= ru.computershik.vk2u

VK2U_CODESIGN_FLAGS = -Cadhoc -Hsha1 -Hsha256 -I$(BUNDLE_ID) -S$(CURDIR)/entitlements.plist

include $(THEOS_MAKE_PATH)/application.mk

# Права на файлы приложения.
#
# WSL выдаёт всему на диске Windows права 777, и chmod там ничего не меняет.
# Каталог сборки поэтому и уносится в файловую систему Linux — но права
# приезжают туда вместе с файлами. Связку с правами 777 LaunchServices не
# регистрирует, а исполняемый файл, открытый на запись всем, система
# запускать отказывается — тихо, без записи в журнале падений.
after-stage::
	@find $(THEOS_STAGING_DIR) -type d -exec chmod 755 {} +
	@find $(THEOS_STAGING_DIR) -type f -exec chmod 644 {} +
	@chmod 755 $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/$(APPLICATION_NAME)

# То же для служебного каталога пакета, и отдельным шагом: layout/DEBIAN
# переносится сюда позже — уже при упаковке, — так что предыдущее правило
# его ещё не застаёт.
before-package::
	@chmod 755 "$(THEOS_STAGING_DIR)/DEBIAN"
	@for script in preinst postinst prerm postrm; do \
		[ -f "$(THEOS_STAGING_DIR)/DEBIAN/$$script" ] && \
			chmod 755 "$(THEOS_STAGING_DIR)/DEBIAN/$$script"; \
	done; true
	@[ -f "$(THEOS_STAGING_DIR)/DEBIAN/control" ] && \
		chmod 644 "$(THEOS_STAGING_DIR)/DEBIAN/control"; true

# Payload/VK2U.app в zip — то же дерево, что кладётся в .deb.
ipa:: package
	@rm -rf $(THEOS_STAGING_DIR)-ipa
	@mkdir -p $(THEOS_STAGING_DIR)-ipa/Payload
	@cp -r $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app \
	       $(THEOS_STAGING_DIR)-ipa/Payload/
	@cd $(THEOS_STAGING_DIR)-ipa && zip -qry \
	       $(CURDIR)/packages/$(APPLICATION_NAME).ipa Payload
	@echo "packages/$(APPLICATION_NAME).ipa"
