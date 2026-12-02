# Сборка RRS под Linux (Docker и нативная, Убунту 26.04)

Два способа получить рабочую сборку:

1. **В Docker-контейнере** на базе **Убунту 26.04 LTS** — контейнер нужен только
   для сборки, готовые файлы забираются в `dist/`, после чего контейнер можно
   удалить. Сборка образа описана в файле
   [`../Dockerfile.ubuntu26.04`](../Dockerfile.ubuntu26.04), управление сборкой —
   скрипт [`../scripts/build_docker.sh`](../scripts/build_docker.sh).
2. **Нативно**, без Docker — системные пакеты ставятся в Убунту, зависимости из
   исходников собираются в локальный префикс. Скрипты
   [`../scripts/build_linux.sh`](../scripts/build_linux.sh) (только симулятор) и
   [`../scripts/build_linux_with_addons.sh`](../scripts/build_linux_with_addons.sh)
   (симулятор со всеми аддонами), подробности в разделе
   «[Сборка без Docker](#сборка-без-docker-убунту-2604-и-новее)».

## Что нужно (для сборки в Docker)

- Убунту (или другой Linux) с установленным и запущенным Docker;
- `git` — для получения исходников;
- доступ в интернет: `apt`, `git clone` (vsg, vsgImGui, KTX);
- около 5 ГБ свободного места: образ зависимостей ~1,4 ГБ, каталог сборки
  `build-docker/` ~2 ГБ, плюс кеш `docker build`;
- место под результат: около 550 МБ на `dist/` без маршрутов и до 1,3 ГБ —
  со всеми четырьмя тестовыми маршрутами;
- если нужен AppImage (цель `appimage`, в `all` не входит): ещё до 6 ГБ на
  `appimage/` — там остаётся и каталог `AppDir`, и сам образ; `appimagetool`
  в Docker-образе уже установлен (в распакованном виде, поэтому работает
  без FUSE и под обычным пользователем);
- 64-разрядная ОС (артефакты собираются под `x86_64`).

## Быстрый старт

```bash
cd <путь к репозиторию>/RRS
./scripts/build_docker.sh
```

Скрипт собирает образ зависимостей, а затем запускает сборку **прямо в этой
папке**: она монтируется в контейнер как `/src/rrs`, контейнер работает под
текущим пользователем. Файлы никуда не копируются (ни `docker cp`, ни
исправления владельца), результат сразу остаётся в `dist/` и `appimage/`:

```
dist/
  bin/        исполняемые файлы (launcher, simulator, viewer, утилиты)
  lib/        библиотеки vsg, vsgXchange, vsgImGui, ktx
  modules/    модели подвижного состава и приборов, lua/ — модули сценариев
  plugins/    плагины
  sdk/        заголовки SDK для сторонних модулей
  cfg/, data/ конфигурация и данные (нужны для запуска)
  routes/     маршруты (копируются из каталога routes/ репозитория)
```

Маршруты (около 750 МБ на все четыре тестовых полигона) в контекст `docker build`
не входят: они не нужны на этапе компиляции, а их исключение экономит время и
трафик. Копирует их цель `dist` (`scripts/make/dist_install.py`) — из `routes/`
в `dist/routes/`, до запуска `appimage`, поэтому маршруты попадают **внутрь**
образа AppImage, а не только рядом с ним. К размеру `dist/` прибавьте размер
скопированных маршрутов.

Полезные варианты запуска:

| Команда | Что делает |
|---|---|
| `./scripts/build_docker.sh --deps-only` | собрать только образ зависимостей, RRS не собирать |
| `./scripts/build_docker.sh --no-build` | не пересобирать образ, собрать RRS в существующем |
| `./scripts/build_docker.sh -j 8` | 8 задач сборки |
| `./scripts/build_docker.sh -t Debug` | отладочная сборка |
| `./scripts/build_docker.sh --no-cache` | без кеша (нужно при смене версий зависимостей) |
| `./scripts/build_docker.sh --routes experimental-polygon_v2.0_ktx` | положить в `dist/routes/` только один маршрут |
| `./scripts/build_docker.sh --routes none` | не копировать маршруты вообще |
| `RRS_ROUTES=... ./scripts/build_docker.sh` | то же через переменные `RRS_ROUTES` / `RRS_ROUTES_SRC` |
| `./scripts/build_docker.sh --addons` | собрать аддоны (`make dist-addons`) и положить их в `dist/` |
| `./scripts/build_docker.sh --appimage` | собрать `appimage/RRS-x86_64.AppImage` (внутри — маршруты из `dist/routes/`) |

Аддоны и образ AppImage по умолчанию **не собираются** — как и цель `all`,
в которую они не входят. Оба флага независимы, их можно комбинировать; оба
работают и через переменные `RRS_ADDONS` / `RRS_APPIMAGE` (`1`/`on`/`true`).
Собираются они внутри образа, а готовые файлы выгружаются вместе с
`bin`, `lib`, `modules` — отдельных ключей для выгрузки не нужно. Аддоны
клонируются по сети, поэтому такая сборка требует доступа в интернет и
занимает заметно больше времени; список аддонов и их ветки берутся из
`scripts/addonsBuilding/addons.yml`.

Сборка без Docker описана ниже (раздел «Сборка без Docker»): обёртки
`../scripts/build_linux.sh` и `../scripts/build_linux_with_addons.sh` вызывают
цели `scripts/Makefile.linux`, например `./scripts/build_linux.sh` — только
симулятор и дистрибутив, `./scripts/build_linux_with_addons.sh` — то же плюс
аддоны, `./scripts/build_linux.sh dist ROUTES=none` — комплект без маршрутов.

## Ручная сборка в Docker (без скрипта)

```bash
# 1. образ зависимостей (исходники RRS в него не копируются)
docker build -f Dockerfile.ubuntu26.04 -t rrs-build:ubuntu-26.04 .

# 2. сборка прямо в рабочей папке: она монтируется как /src/rrs
docker run --rm \
  --user "$(id -u):$(id -g)" \
  --volume "$PWD:/src/rrs" \
  --workdir /src/rrs \
  --env HOME=/tmp \
  --env APPIMAGE_EXTRACT_AND_RUN=1 \
  rrs-build:ubuntu-26.04 \
  make --no-print-directory -C /src/rrs -f scripts/Makefile.linux \
    BUILD_DIR=/src/rrs/build-docker dist
```

Маршруты при этом копирует цель `dist` (до `appimage`), а аддоны и образ
AppImage по умолчанию не собираются — их включают целями `dist-addons` и
`appimage` соответственно:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  --volume "$PWD:/src/rrs" --workdir /src/rrs \
  --env HOME=/tmp --env APPIMAGE_EXTRACT_AND_RUN=1 \
  rrs-build:ubuntu-26.04 \
  make --no-print-directory -C /src/rrs -f scripts/Makefile.linux \
    dist dist-addons appimage
```

## Сборка без Docker (Убунту 26.04 и новее)

Системные библиотеки ставятся пакетами дистрибутива, а то, чего в репозиториях
Убунту нет — **VulkanSceneGraph, vsgXchange, vsgImGui и KTX** — собирается из
исходников в локальный префикс `.deps/install`. Все шаги описаны целями
[`../scripts/Makefile.linux`](../scripts/Makefile.linux); запускать их удобно
через обёртки [`../scripts/build_linux.sh`](../scripts/build_linux.sh) и
[`../scripts/build_linux_with_addons.sh`](../scripts/build_linux_with_addons.sh).
Ниже описано, что именно делает каждая цель и как повторить это вручную.

### 1. Системные пакеты

```bash
sudo apt install build-essential ninja-build pkg-config git cmake \
    qt6-base-dev qt6-pdf-dev qt6-serialbus-dev qt6-l10n-tools qt6-tools-dev \
    libvulkan-dev vulkan-tools glslang-tools glslang-dev \
    libgl1-mesa-dev libglu1-mesa-dev \
    libopenal-dev liblua5.4-dev \
    libassimp-dev libfreetype-dev zlib1g-dev libpng-dev \
    libx11-dev libxcb1-dev libxkbcommon-x11-dev libwayland-dev \
    libxrandr-dev libxcursor-dev libxi-dev libudev-dev \
    libsfml-dev sol2-dev python3 python3-yaml \
    squashfs-tools
```

| Пакеты | Что дают |
|---|---|
| `build-essential`, `git`, `pkg-config` | компилятор, доступ к исходникам, поиск библиотек |
| `cmake` (≥ 3.29), `ninja-build` | сама сборка |
| `qt6-base-dev`, `qt6-tools-dev` | GUI; `qt6-tools-dev` даёт `Qt6LinguistTools` — без него не собирается лаунчер |
| `qt6-pdf-dev`, `qt6-serialbus-dev`, `qt6-l10n-tools` | просмотр PDF, шина CAN, утилиты переводов |
| `libvulkan-dev`, `vulkan-tools`, `glslang-tools`, `glslang-dev` | Vulkan, `vulkaninfo` и компиляция GLSL в SPIR-V; без glslang вьювер падает с `not compiled with GLSLang` |
| `libgl1-mesa-dev`, `libglu1-mesa-dev` | OpenGL и GLU для vsg |
| `libopenal-dev` | звук |
| `liblua5.4-dev` | сценарии на Lua (`modules/lua`) |
| `libassimp-dev`, `libfreetype-dev`, `zlib1g-dev`, `libpng-dev` | загрузка моделей, шрифты, сжатие текстур |
| `libsfml-dev`, `sol2-dev` | SFML 3.0 для симулятора, Lua-биндинги |
| `python3`, `python3-yaml` | загрузка и сборка аддонов: `scripts/addonsBuilding/addons.py` читает `addons.yml` |
| `squashfs-tools` | упаковка AppImage: `mksquashfs`, который вызывает `appimagetool` |
| `libx11-dev`, `libxcb1-dev`, `libxkbcommon-x11-dev`, `libwayland-dev`, `libxrandr-dev`, `libxcursor-dev`, `libxi-dev`, `libudev-dev` | окна и ввод Qt |

Проверить, что всё нашлось (цель `check` сверяет инструменты, CMake-конфиги и
`pkg-config`-модули):

```bash
./scripts/build_linux.sh check
```

### 2. Сборка скриптом

Скрипты [`../scripts/build_linux.sh`](../scripts/build_linux.sh) и
[`../scripts/build_linux_with_addons.sh`](../scripts/build_linux_with_addons.sh) —
тонкие обёртки: они проверяют наличие утилиты `make` и передают ему все
параметры. Сами цели сборки описаны в
[`../scripts/Makefile.linux`](../scripts/Makefile.linux), поэтому их можно
вызывать и напрямую:

```bash
make -C . -f scripts/Makefile.linux dist JOBS=16
```

| Цель | Что делает |
|---|---|
| `all` | все этапы симулятора и аддонов по порядку зависимостей, без AppImage (цель по умолчанию) |
| `check` | проверка инструментов и системных библиотек |
| `deps` | сборка того, чего нет в пакетах, в `.deps/install` |
| `simulator` | конфигурирование и сборка RRS в `build/` |
| `dist` | `cmake --install`, артефакты и маршруты в `dist/` |
| `addons` | загрузка и сборка аддонов в `external_addons/` |
| `dist-addons` | перенос собранных аддонов в `dist/` |
| `appimage` | упаковка `dist/` в `appimage/RRS-x86_64.AppImage` (зависит только от `dist`) |
| `appimage-clean` | удаление каталога `appimage/` |
| `clean` | полная очистка (см. ниже) |
| `clean-artifacts` | очистка только `build/` и `dist/` |

```bash
./scripts/build_linux.sh                            # только симулятор: check deps simulator dist
./scripts/build_linux.sh dist                       # только симулятор и дистрибутив
./scripts/build_linux.sh simulator BUILD_TYPE=Debug # отладочная сборка
./scripts/build_linux_with_addons.sh                # всё, включая аддоны
./scripts/build_linux_with_addons.sh all JOBS=16    # все этапы, 16 задач сборки
./scripts/build_linux_with_addons.sh addons ADDONS_FLAGS=--only\ tep70
./scripts/build_linux_with_addons.sh dist-addons    # аддоны в dist/
./scripts/build_linux.sh appimage APPIMAGE_FULL=0   # образ без данных и маршрутов
```

Порядок шагов задаётся зависимостями целей, а не порядком в командной строке:

```
all → dist-addons → addons → dist → simulator → check + deps
```

AppImage в `all` не входит: образ собирается отдельной целью `appimage`
(`appimage → dist`).

Каждая цель выполняется один раз за запуск, поэтому `all` — полный цикл без
повторных шагов. Цели работают независимо от текущего каталога.

Что делает `deps`:

1. проверяет системные зависимости (цель `check`);
2. собирает из исходников то, чего нет в пакетах, в `.deps/install`
   (исходники — в `.deps/src`): `vsg` v1.1.18, `vsgXchange` v1.1.15,
   `vsgImGui` (ветка `master-RRS`), `KTX` (коммит `983695c105618462b8e96458b378222e99faec98`),
   а `sol2` и `SFML` — только если их системных CMake-конфигураций не нашлось.

Уже собранные зависимости повторно не собираются — по отметкам в `.deps`, так
что повторный запуск продолжает с места остановки.

Артефакты native-сборки кладутся **не** в `build/`: проект задаёт выходные пути
относительно каталога сборки (`../../bin`, `../../lib`), поэтому исполняемые
файлы, библиотеки, модули и плагины оказываются в корне репозитория —
в `bin/`, `lib/`, `modules/`, `plugins/`. Там же лежат `cfg/` и `data/`, а
маршруты — в `routes/`, так что комплект для запуска собирать не нужно.

Сам `cmake --install` кладёт только `sdk/` (CMake-пакет для сторонних модулей)
и `modules/lua/`, поэтому цель `dist` дополнительно копирует `bin/`, `lib/`,
`modules/`, `plugins/`, `cfg/`, `data/`, `fonts/`, `themes/` и библиотеки
зависимостей из `.deps/install/lib` — иначе в `dist/` не было бы ни одного
исполняемого файла. Маршруты попадают в `dist/routes/`.

Переменные задаются в командной строке make или в окружении:

| Переменная | Назначение |
|---|---|
| `BUILD_DIR`, `DIST_DIR` | каталог сборки и каталог дистрибутива |
| `BUILD_TYPE` | `Release` (по умолчанию) или `Debug` |
| `JOBS`, `GENERATOR` | число задач сборки и генератор CMake (по умолчанию Ninja) |
| `CMAKE_ARGS` | дополнительные параметры `cmake` |
| `DEPS_PREFIX`, `DEPS_SRC_DIR`, `EXTRA_PREFIX_PATH` | префикс зависимостей, исходники, дополнительный `CMAKE_PREFIX_PATH` |
| `ROUTES`, `ROUTES_SRC` | список маршрутов (`all` / `none` / имена) и их исходный каталог |
| `ADDONS_CONFIG`, `ADDONS_FLAGS`, `ADDONS_DIR`, `SDK_DIR` | конфиг аддонов, флаги `addons.py`, каталог аддонов, каталог SDK |
| `APPIMAGE_DIR`, `APPIMAGE_NAME`, `APPIMAGE_ARCH` | каталог упаковки, имя образа и его архитектура |
| `APPIMAGE_ENTRY` | точка входа из `bin/` (по умолчанию `launcher`) |
| `APPIMAGE_FULL` | `1` — в образ входят `data/` и `routes/`, `0` — только симулятор |
| `APPIMAGE_EXCLUDE` | файл со списком исключаемых файлов для `appimagetool` |
| `APPIMAGETOOL`, `APPIMAGE_RUNTIME` | путь к `appimagetool` и к файлу runtime |

### 2.1 Аддоны (цели `addons` и `dist-addons`)

Аддоны — отдельные репозитории (тепловозы, вагоны, оборудование), которые
собираются как подключаемые модули RRS. Перечень, ссылки и ветки описаны в
[`../scripts/addonsBuilding/addons.yml`](../scripts/addonsBuilding/addons.yml),
загрузчик и сборщик — `../scripts/addonsBuilding/addons.py`.

```bash
./scripts/build_linux_with_addons.sh addons                            # все аддоны
./scripts/build_linux_with_addons.sh addons ADDONS_FLAGS="--only tep70 --only chs2t"
./scripts/build_linux_with_addons.sh dist-addons                       # аддоны в dist/
./scripts/build_linux_with_addons.sh                                   # симулятор, dist и аддоны
```

Как это работает:

1. репозиторий аддона загружается в `external_addons/<аддон>` (каталог в корне
   репозитория, в git не входит; путь переопределяется переменной `ADDONS_DIR`);
2. аддон собирается CMake-ом против SDK из `dist/sdk`, поэтому цель `addons`
   зависит от `dist`. Сборка идёт в `external_addons/<аддон>/build`, готовые
   модули остаются в `external_addons/<аддон>/modules/<цель>/*.so`;
3. если сборка падает, а в `addons.yml` перечислены запасные ветки
   (`branches`, например у ТЭП70 — `devel` и `devel-for-1.10.0`), загрузчик
   пробует их по порядку: ветка переключается в том же клоне, каталог сборки
   сбрасывается;
4. цель `dist-addons` переносит модули, конфигурацию и данные аддонов в
   `dist/modules/`, `dist/cfg/`, `dist/data/` — аддоны становятся частью
   дистрибутива.

Сборка не прерывается из-за одного неудачного аддона: остальные собираются, а в
конце выводится отчёт — сколько загружено, собрано и пропущено, и по каждому
пропущенному причина (последняя строка ошибки компиляции). Полный вывод —
в `external_addons/logs/addons-<дата>-<время>.log`, состояние загрузки —
в `external_addons/addons.manifest.json`. Код возврата равен 1 только если не
удалось загрузить ни одного аддона.

В `addons.yml` у аддона есть поля `name`, `url`, `branch`, `branches`,
`commit` (пусто — последний коммит ветки), `subdirectory`, `license`,
`homepage`, `clone` (глубина, подмодули, таймаут, повторы) и `build`
(`enabled` — собирать ли, `install` — переносить ли в дистрибутив).

### 2.2 Полная очистка (цель `clean`)

```bash
./scripts/build_linux.sh clean
```

Удаляет всё, что появилось в результате сборки, установки и загрузки аддонов:

| Что удаляется | Путь |
|---|---|
| Каталог сборки CMake | `build/` (или `BUILD_DIR`) |
| Исполняемые файлы | `bin/` |
| Библиотеки | `lib/` |
| Подключаемые модули | `modules/` |
| Плагины | `plugins/` |
| Каталог дистрибутива | `dist/` (или `DIST_DIR`) |
| Зависимости: исходники и сборки | `.deps/src/` |
| Зависимости: установленные | `.deps/install/` |
| Каталог зависимостей целиком | `.deps/` |
| Аддоны: исходники, сборки и кеш | `external_addons/` в корне репозитория |

`cfg/` и `data/` не трогаются: они входят в репозиторий, это исходные данные, а
не результат сборки.

Если нужно сохранить зависимости и аддоны, а удалить только результат сборки —
цель `clean-artifacts`: она убирает `build/` и `dist/`, но не `.deps/` и не
`external_addons/`:

```bash
./scripts/build_linux.sh clean-artifacts
```

Свои пути (если каталоги переопределялись при сборке):

```bash
make -f scripts/Makefile.linux clean BUILD_DIR=build-debug \
    DIST_DIR=/opt/rrs DEPS_PREFIX=/opt/rrs-deps
```

Особенности:

- `clean` ничего не собирает и не проверяет зависимости — его можно вызвать на
  сломанном дереве;
- повторный вызов безопасен: уже удалённое печатается как `[НЕТ]`;
- есть защита от удаления `/` и корня репозитория;
- после `clean` зависимости (VulkanSceneGraph, vsgXchange, vsgImGui, KTX)
  собираются заново — это 10–20 минут; если пересборка не нужна, собирайте
  зависимости отдельно: `./scripts/build_linux.sh deps`.

### 2.3 AppImage (цель `appimage`)

Цель собирает из готового `dist/` один самодостаточный файл
`appimage/RRS-x86_64.AppImage`, который запускается без установки:

```bash
./scripts/build_linux.sh appimage            # полный образ: data + маршруты
./scripts/build_linux.sh appimage APPIMAGE_FULL=0   # только симулятор, быстрая проверка
```

Что происходит:

1. `dist/` копируется в `appimage/AppDir/`;
2. `scripts/appimage/collect-libs.sh` переносит в `AppDir/usr/plugins` плагины
   Qt (платформы, стили, форматы изображений) и копирует в `AppDir/usr/lib` все
   библиотеки, от которых зависят бинарники, модули и плагины;
3. `appimagetool` упаковывает `AppDir` в `appimage/RRS-x86_64.AppImage`.

Что не упаковывается: glibc и загрузчик (`ld-linux`) — образ запускается на
любом дистрибутиве с подходящим glibc, а не только на том, где собирался.
Остальные системные библиотеки (Qt, Vulkan, OpenGL, X11, xcb, звук) лежат
внутри образа.

Требования к системе для упаковки:

| Что | Зачем |
|---|---|
| `appimagetool` | упаковка `AppDir` в файл; ставится отдельно, в make не скачивается |
| `squashfs-tools` | `mksquashfs`, который вызывает `appimagetool` |
| `fuse3` (необязательно) | запуск образа без распаковки; если FUSE нет, make сам включает `APPIMAGE_EXTRACT_AND_RUN=1` |

Установка `appimagetool` (один раз):

```bash
sudo curl -fSL -o /usr/local/bin/appimagetool \
    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
sudo chmod +x /usr/local/bin/appimagetool
appimagetool --version
```

В Docker-образе (`Dockerfile.ubuntu26.04`) `appimagetool` уже установлен, причём
в распакованном виде: сам файл — тоже AppImage, а его runtime под обычным
пользователем не работает (не может создать симлинку рядом с собой в
`/usr/local/bin`). Поэтому `appimage` работает сразу после
`./scripts/build_docker.sh --appimage`.

Запуск готового образа:

```bash
chmod +x appimage/RRS-x86_64.AppImage
./appimage/RRS-x86_64.AppImage
```

Если FUSE в системе нет, образ запускается с распаковкой:

```bash
APPIMAGE_EXTRACT_AND_RUN=1 ./appimage/RRS-x86_64.AppImage
```

Особенности:

- `appimage` зависит только от `dist`, поэтому образ можно собрать без аддонов:
  `./scripts/build_linux.sh appimage`; по умолчанию (без аргументов) образ не
  собирается — ни `build_linux.sh`, ни `build_linux_with_addons.sh`;
- `APPIMAGE_FULL=0` исключает `data/` и `routes/` — образ выходит около
  100 МБ вместо гигабайтов, это удобно для проверки самой упаковки;
- `appimage-clean` удаляет каталог `appimage/` целиком (вместе с образом);
- `clean` также убирает `appimage/`.

### 3. Ручная сборка (только cmake)

Если скрипт по каким-то причинам не подходит, те же шаги командами.
Зависимости собираются статически (`BUILD_SHARED_LIBS=OFF`): библиотеки
вкомпоновываются в исполняемые файлы, поэтому в `dist/lib` их нет.

```bash
DEPS="$PWD/.deps/install"

# VulkanSceneGraph: ShaderCompiler обязателен, ShaderOptimizer выключен
git clone --depth 1 --branch v1.1.18 \
    https://github.com/vsg-dev/VulkanSceneGraph.git .deps/src/vsg
cmake -S .deps/src/vsg -B .deps/src/vsg/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_PREFIX_PATH="$DEPS" \
      -DVSG_SUPPORTS_ShaderCompiler=ON -DVSG_SUPPORTS_ShaderOptimizer=OFF \
      -DVSG_SUPPORTS_Windowing=ON
cmake --build .deps/src/vsg/build -j "$(nproc)"
cmake --install .deps/src/vsg/build

# vsgXchange
git clone --depth 1 --branch v1.1.15 \
    https://github.com/vsg-dev/vsgXchange.git .deps/src/vsgXchange
cmake -S .deps/src/vsgXchange -B .deps/src/vsgXchange/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_PREFIX_PATH="$DEPS"
cmake --build .deps/src/vsgXchange/build -j "$(nproc)"
cmake --install .deps/src/vsgXchange/build

# vsgImGui: ветка master-RRS (в vsgImGui 0.9 и стабильных тегах vsg 1.1.16
# использует поля vsg::GraphicsPipelineState, удалённые в vsg)
git clone --depth 1 --recursive --shallow-submodules --branch master-RRS \
    https://github.com/maisvendoo/vsgImGui.git .deps/src/vsgImGui
cmake -S .deps/src/vsgImGui -B .deps/src/vsgImGui/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_PREFIX_PATH="$DEPS"
cmake --build .deps/src/vsgImGui/build -j "$(nproc)"
cmake --install .deps/src/vsgImGui/build

# KTX-Software: закреплённый коммит (в релизах 4.x vsgXchange не находит
# нужные ktxTexture_* функции). --branch с SHA-1 git не принимает, поэтому
# сначала обычное клонирование, затем fetch и checkout коммита
git clone https://github.com/KhronosGroup/KTX-Software.git .deps/src/KTX-Software
git -C .deps/src/KTX-Software fetch --depth 1 origin 983695c105618462b8e96458b378222e99faec98
git -C .deps/src/KTX-Software checkout FETCH_HEAD
cmake -S .deps/src/KTX-Software -B .deps/src/KTX-Software/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_PREFIX_PATH="$DEPS" \
      -DKTX_FEATURE_TESTS=OFF -DKTX_FEATURE_TOOLS=OFF -DKTX_FEATURE_DOC=OFF \
      -DKTX_FEATURE_JNI=OFF -DKTX_FEATURE_PY=OFF \
      -DKTX_FEATURE_VK_UPLOAD=ON -DKTX_FEATURE_GL_UPLOAD=OFF
cmake --build .deps/src/KTX-Software/build -j "$(nproc)"
cmake --install .deps/src/KTX-Software/build

# сам RRS
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_PREFIX_PATH="$PWD/.deps/install" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCLIENT_BUILD=ON -DBUILD_TESTING=OFF
cmake --build build -j "$(nproc)"
```

### 4. Запуск после нативной сборки

```bash
cd bin
./launcher
```

- запускать нужно из `bin/` в корне репозитория: корень комплекта приложения
  вычисляют как каталог на уровень выше рабочего (см. «Запуск собранного»);
- маршруты берутся из `routes/` в корне репозитория;
- шрифты и темы оформления берутся из `fonts/` и `themes/` корня комплекта: при
  запуске из `dist/bin` эти каталоги должны лежать в `dist/` (цель `dist` копирует
  их), иначе вьювер пишет `Could not load font file!` и падает;
- нужен Vulkan-драйвер. Для проверки без видеокарты:
  `sudo apt install mesa-vulkan-drivers` и `LIBGL_ALWAYS_SOFTWARE=1`;
- симулятор запускается так же: `./simulator --route=<имя маршрута> --scenario=hello_scenario`
  (имя маршрута — имя каталога в `routes/`, сценарий — имя каталога в `scenarios/`).

### 5. Отличия нативной сборки от Docker-сборки

- **CMake 4.x** (в Убунту 26.04) несовместим с `cmake_minimum_required < 3.5`
  в конфигурациях части зависимостей. Скрипт добавляет
  `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`; при ручном конфигурировании добавляйте
  этот флаг, если видите ошибку про `cmake_minimum_required`.
- **`glslang`** — пакеты `glslang-tools` и `glslang-dev` (пакета `libglslang-dev`
  в Убунту 26.04 нет). `glslang-dev` обязателен: без его CMake-конфигурации
  VulkanSceneGraph молча выключает компиляцию шейдеров (`VSG_SUPPORTS_ShaderCompiler`),
  и симулятор с вьювером падают с `not compiled with GLSLang`.
- **`SFML 3.0` и `sol2 3.5`** берутся пакетами; из исходников скрипт собирает их
  только если системных конфигураций нет.
- **Версии** зависимостей задаются в одном файле — `scripts/versions.env`; его
  подключают `scripts/build_linux.sh` и `scripts/Makefile.linux`, а те же значения
  по умолчанию повторены в `ARG` у `Dockerfile.ubuntu26.04`. Переопределяются
  переменными окружения: `VSG_VERSION`, `VSGXCHANGE_VERSION`, `VSGIMGUI_VERSION`,
  `SOL2_VERSION`, `KTX_VERSION`.
- **Совместимость с системой**: нативная сборка работает только на Убунту 26.04
  и новее (glibc 2.42); Docker-сборка переносима между хостами.

## Что происходит внутри образа

**Стадия `deps`** — системные пакеты Убунту 26.04 (CMake 4.2, Ninja, Qt 6.10,
Vulkan, glslang, OpenAL, Lua 5.4, assimp, FreeType, SFML 3.0, sol2, X11/xcb,
libcurl) и исходники, собранные вручную в `/opt/rrs-deps`:
`vsg` v1.1.18, `vsgXchange` v1.1.15, `vsgImGui` (ветка `master-RRS`),
`KTX-Software` (конкретный коммит `main`, см. ниже). На этом образ заканчивается:
исходники RRS в него не копируются.

Сам симулятор собирается отдельным шагом — `docker run` с монтированием рабочей
папки в `/src/rrs`. Цель `dist` (`cmake --build` + `cmake --install` +
`scripts/make/dist_install.py`) выкладывает `bin/`, `lib/`, `modules/`,
`plugins/`, `cfg/`, `data/`, `fonts/`, `themes/`, `README.md` из
`docs/DIST_LINUX_README.md` и маршруты в `dist/routes/`. Каталог сборки —
`build-docker/` (свой на контейнер: CMake хранит в кеше путь к исходникам, а
внутри контейнера он другой). Аддоны в образе не собираются: их собирают
отдельно целью `addons` и переносят целью `dist-addons`.

Слои кешируются: при изменении только кода RRS пересобирается не образ, а
шаг `docker run` — и он инкрементальный: каталог сборки лежит в рабочей папке.

Версии зависимостей задаются через `ARG` в Dockerfile (значения по умолчанию —
те же, что в `scripts/versions.env`) или переменные окружения
(`VSG_VERSION`, `VSGXCHANGE_VERSION`, `VSGIMGUI_VERSION`, `KTX_VERSION`).
При их изменении собирайте с `--no-cache`.

## Особенности этой сборки

- **`glslang`** ставится пакетом `glslang-dev` (в Убунту 26.04 он так называется,
  пакета `libglslang-dev` больше нет). Без него VulkanSceneGraph молча выключает
  ShaderCompiler, и вьювер падает с `not compiled with GLSLang`.
- **vsg ShaderCompiler** собирается включённым (`-DVSG_SUPPORTS_ShaderCompiler=ON`),
  ShaderOptimizer — выключенным (нет `SPIRV-Tools-opt`).
- **KTX-Software** собирается из конкретного коммита `main`: в релизах 4.x нет
  поля `ktxBasisParams::codec`, которое использует код RRS.
- **`SFML 3.0`, `sol2 3.5`, `Qt 6.10`** берутся из репозиториев Убунту 26.04,
  из исходников не собираются.

## Запуск собранного

Приложения RRS вычисляют корень комплекта от **текущего рабочего каталога**
(корень = каталог на уровень выше рабочего), а не от пути к исполняемому файлу.
Поэтому запускать нужно из каталога `bin/`:

```bash
cd dist/bin
./launcher
```

- `cfg/`, `data/`, `routes/`, `modules/`, `plugins/`, `lib/` должны лежать на
  уровень выше `bin/`, то есть в `dist/`;
- если запустить `./dist/bin/launcher` из корня комплекта, лаунчер откроется, но
  список маршрутов будет пустым — маршруты он ищет в каталоге на уровень выше
  рабочего;
- нужен X11 (или Wayland) и Vulkan-драйвер; для проверки без видеокарты —
  `LIBGL_ALWAYS_SOFTWARE=1` и `QT_QPA_PLATFORM=xcb` (Mesa/lavapipe);
- маршруты лежат в `dist/routes/` — их копирует туда цель `dist`
  (см. переменную `ROUTES`); лаунчер просматривает только вложенные каталоги, а название
  маршрута берёт из `description.xml` (тег `Route/Title`).

Какие пакеты нужны в системе для такого запуска — в разделе «Что установить в
систему для запуска Docker-сборки» ниже.

## Что установить в систему для запуска Docker-сборки

В `dist/` лежат только артефакты сборки: бинарники, библиотеки RRS (`lib/`),
плагины (`plugins/`), модули аддонов (`modules/<аддон>/`) и данные (`cfg/`,
`data/`, `routes/`). Системных библиотек там нет, поэтому на машине, где вы будете запускать собранное, нужен минимальный набор
пакетов. Для Убунту 26.04 он такой:

```bash
sudo apt install libqt6core6t64 libqt6gui6 libqt6widgets6 libqt6network6 \
    libqt6xml6 qt6-qpa-plugins libqt6serialbus6 libqt6pdf6 \
    libvulkan1 mesa-vulkan-drivers \
    liblua5.4-0 libfreetype6 libassimp6 libopenal1 \
    libsfml-system3.0 libsfml-window3.0 \
    fontconfig fonts-dejavu-core
```

| Пакеты | Что дают |
|---|---|
| `libqt6core6t64`, `libqt6gui6`, `libqt6widgets6`, `libqt6network6`, `libqt6xml6` | Qt6: ядро, GUI, виджеты, сеть, XML |
| `qt6-qpa-plugins` | плагин платформы xcb и его зависимости (`libxcb-cursor0`, `libxkbcommon-x11-0` и т. д.) |
| `libqt6serialbus6`, `libqt6pdf6` | шина CAN, просмотр PDF |
| `libvulkan1`, `mesa-vulkan-drivers` | загрузчик Vulkan и программный драйвер lavapipe |
| `liblua5.4-0` | сценарии на Lua |
| `libfreetype6`, `libassimp6`, `libopenal1` | шрифты, модели, звук |
| `libsfml-system3.0`, `libsfml-window3.0` | SFML 3.0 для симулятора |
| `fontconfig`, `fonts-dejavu-core` | поиск шрифтов и сами шрифты |

- `-dev`-пакеты не нужны — они требуются только для сборки (см. «Системные пакеты»);
- система должна быть **Убунту 26.04 или новее**: артефакты собраны на 26.04
  (glibc 2.42), на 24.04 и старше они не запустятся — используйте контейнер
  `ubuntu:26.04` с примонтированным `dist/`;
- `LD_LIBRARY_PATH` при запуске задавать не нужно: у бинарников прописан RPATH
  на `../lib`;
- без видеокарты `mesa-vulkan-drivers` даёт программный Vulkan (lavapipe), а без
  дисплея помогает `xvfb` вместе с `QT_QPA_PLATFORM=xcb` и `LIBGL_ALWAYS_SOFTWARE=1`;
- AppImage (цель `appimage`) ничего из этого не требует: Qt, Vulkan, X11 и звук
  лежат внутри образа, снаружи нужен только подходящий glibc — см.
  «[AppImage](#23-appimage-цель-appimage)».

Проверить, что на машине есть всё нужное (выводятся только ненайденные библиотеки;
`modules/` указан в `LD_LIBRARY_PATH` потому, что `ldd` не смотрит в каталог самого
файла):

```bash
cd dist
for f in bin/* lib/*.so* modules/*.so modules/*/*.so plugins/*.so; do
    LD_LIBRARY_PATH="$PWD/lib:$PWD/modules:$PWD/modules/*" ldd "$f" 2>/dev/null
done | awk '/not found/{print $1}' | sort -u
```

Пустой вывод — всё найдено. Если что-то вывелось, пакет подбирается по имени
библиотеки: `libQt6SerialBus.so.6` → `libqt6serialbus6`, `libQt6Pdf.so.6` →
`libqt6pdf6`, `libsfml-system.so.3.0` → `libsfml-system3.0`,
`libsfml-window.so.3.0` → `libsfml-window3.0`, `liblua5.4.so.0` →
`liblua5.4-0`.

Проверено: в чистом контейнере `ubuntu:26.04` только с этими пакетами (без
компилятора и `-dev`-пакетов) проверка выше не находит пропущенных библиотек,
`simulator` работает, `launcher` рисует интерфейс.

## Если что-то не работает

| Симптом | Причина / решение |
|---|---|
| `not compiled with GLSLang` при запуске вьювера | VulkanSceneGraph собран без компилятора шейдеров. Нативная сборка: не установлен `glslang-dev` — поставьте пакет и пересоберите зависимости (`./scripts/build_linux.sh deps`). Docker-образ: пересоберите образ (`--no-cache`) |
| `imgui-error ... Could not load font file!` | в каталоге установки нет `fonts/` (и `themes/`). Цель `dist` копирует их; при ручной сборке скопируйте `fonts/` и `themes/` рядом с `bin/` |
| `zsh: segmentation fault (core dumped) ./viewer` | следствие предыдущих двух пунктов (нет шейдеров и/или шрифта): сначала устраните `not compiled with GLSLang` и `Could not load font file!`, затем запускайте вьювер снова |
| Двоичные файлы не запускаются на хосте | артефакты собраны на Убунту 26.04 (glibc 2.42); на более старом хосте нужен контейнер той же версии |
| `error while loading shared libraries: libQt6*.so.6` | в системе нет пакетов Qt6 — см. «Что установить в систему для запуска Docker-сборки» |
| `Could not load the Qt platform plugin "xcb"` | не установлен `qt6-qpa-plugins` |
| `vsg::Instance::create(...) failed to create VkInstance` | нет Vulkan-драйвера: `sudo apt install mesa-vulkan-drivers` |
| `Не найден .../Dockerfile.ubuntu26.04` | файл сборки переименован или отсутствует; путь можно задать через `RRS_DOCKERFILE` |
| `ОШИБКА: не найден appimagetool` при `appimage` | установите `appimagetool` (см. «AppImage») или укажите путь: `APPIMAGETOOL=/path/to/appimagetool` |
| `dlopen(): error ... libfuse.so.2` при запуске AppImage | нет FUSE: запускайте с `APPIMAGE_EXTRACT_AND_RUN=1` |
| `Образ ... не найден` при `--no-build` | сначала соберите образ: `./scripts/build_docker.sh --deps-only` |
| Список маршрутов в лаунчере пуст | лаунчер запущен не из `bin/`; корень комплекта вычисляется от рабочего каталога, см. «Запуск собранного» |
| В `dist/routes/` нет маршрутов | каталог `routes/` пуст или не загружен, либо задан `ROUTES=none`; список задаётся переменными `ROUTES` и `ROUTES_SRC` |
| `Could not find a package configuration file ... Qt6LinguistTools` (нативная сборка) | не установлен `qt6-tools-dev` — без него не собирается лаунчер |
| `Compatibility with CMake < 3.5 has been removed` (нативная сборка) | старые конфигурации зависимостей; добавьте `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` (цель `simulator` добавляет его сама) |
| `Could not find vsg / vsgXchange / vsgImGui / KTX` (нативная сборка) | зависимости не собраны: `./scripts/build_linux.sh deps` |
| `module 'triggers_fabric' not found` (нативная сборка) | в сборочном дереве нет `modules/lua` — пересоберите RRS: `cmake --build build --target rrs_lua` |
| Аддон не появился в `dist/modules/` | аддон не загрузился или не собрался: запустите `./scripts/build_linux_with_addons.sh addons` и посмотрите отчёт в конце вывода; подробности — в `external_addons/logs/` |
| Сообщения `proxychains ... DLL init` | посторонний шум перехватчика в окружении, к сборке не относится |

## Смежные документы

- [BUILD_MACOS.md](BUILD_MACOS.md) — сборка на macOS;
- [Руководство разработчика.pdf](Руководство%20разработчика.pdf) — сборка на Windows;
- [README](../README.md) — список зависимостей и общие сведения;
- [addons.yml](../scripts/addonsBuilding/addons.yml) — перечень аддонов, их репозитории и ветки;
- [Makefile.linux](../scripts/Makefile.linux) — цели сборки, переменные и порядок шагов.
