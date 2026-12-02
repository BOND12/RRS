#!/usr/bin/env bash
#
# Сборка RRS в Docker-контейнере на базе Убунту 26.04 LTS.
#
# Скрипт выполняет два шага:
#   1. docker build — собирает образ зависимостей (системные пакеты плюс
#      vsg, vsgXchange, vsgImGui и KTX в /opt/rrs-deps). Исходники RRS в
#      образ НЕ копируются, поэтому слой кешируется и не пересобирается
#      при правках кода;
#   2. docker run — монтирует ЭТУ рабочую папку как /src/rrs и собирает
#      проект прямо в ней. Контейнер запускается под текущим пользователем
#      (--user), поэтому dist/ и appimage/ сразу принадлежат ему: ни
#      docker cp, ни исправления владельца не нужно.
#
# Каталог сборки у контейнера свой — build-docker/. Общий с нативной сборкой
# build/ использовать нельзя: CMake хранит в кеше путь к исходникам, а внутри
# контейнера он другой (/src/rrs), поэтому кеш пришлось бы выбрасывать.
#
# Результат: dist/ (bin, lib, modules, plugins, cfg, data, fonts, themes,
# routes) и, при --appimage, appimage/RRS-x86_64.AppImage. Каталог сборки —
# build-docker/.
#
# Маршруты: цель dist раскладывает их в dist/routes (scripts/make/dist_install.py),
# а цель appimage зависит от dist. Значит маршруты копируются ДО упаковки и
# попадают внутрь образа, а не после того, как он уже готов.
#
# Аддоны и образ AppImage по умолчанию НЕ собираются — как и make-цель all,
# в которую они не входят. Включаются явными флагами --addons и --appimage.
#
# Примеры:
#   ./scripts/build_docker.sh
#   ./scripts/build_docker.sh --jobs 16
#   ./scripts/build_docker.sh --deps-only   # только образ зависимостей
#   ./scripts/build_docker.sh --no-build    # не пересобирать образ
#   ./scripts/build_docker.sh --routes experimental-polygon_v2.0_ktx
#   ./scripts/build_docker.sh --addons      # + аддоны
#   ./scripts/build_docker.sh --appimage    # + образ AppImage
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=versions.env
. "${SCRIPT_DIR}/versions.env"

# --- Значения по умолчанию (переопределяются переменными окружения) --------
IMAGE="${RRS_DOCKER_IMAGE:-rrs-build:ubuntu-26.04}"
BUILD_TYPE="${RRS_BUILD_TYPE:-Release}"
JOBS="${RRS_JOBS:-$(nproc)}"
# Маршруты: каталог-источник и что копировать (all | none | список через запятую)
ROUTES_SRC="${RRS_ROUTES_SRC:-${ROOT_DIR}/routes}"
ROUTES="${RRS_ROUTES:-all}"
# Каталог сборки контейнера (относительно /src/rrs): свой, чтобы не
# конфликтовать с нативным build/ (см. шапку файла).
BUILD_DIR="${RRS_BUILD_DIR:-build-docker}"
# Аддоны и образ AppImage по умолчанию НЕ собираются: их включают флагами
# --addons/--appimage (или переменными окружения RRS_ADDONS/RRS_APPIMAGE).
ADDONS="${RRS_ADDONS:-0}"
APPIMAGE="${RRS_APPIMAGE:-0}"

# Приводит значение к 1/0: принимает 1, on, true, yes (регистр не важен)
rrs_flag() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        1 | on | true | yes) echo 1 ;;
        *) echo 0 ;;
    esac
}

ADDONS="$(rrs_flag "${ADDONS}")"
APPIMAGE="$(rrs_flag "${APPIMAGE}")"

DOCKER_BIN="${DOCKER:-docker}"

NO_CACHE=0
PULL=0
DO_BUILD=1
DEPS_ONLY=0

usage() {
    cat <<EOF
Использование: $(basename "$0") [параметры]

Сборка идёт прямо в этой папке: она монтируется в контейнер как /src/rrs,
поэтому результат (dist/, appimage/) остаётся здесь и принадлежит текущему
пользователю. Копирования файлов в контейнер и обратно нет.

Параметры:
  -i, --image ИМЯ        Имя образа (по умолчанию: ${IMAGE})
  -t, --build-type ТИП   Тип сборки: Release | RelWithDebInfo | Debug (по умолчанию: ${BUILD_TYPE})
      --deps-only        Собрать только образ зависимостей и выйти
  -j, --jobs N           Число параллельных задач (по умолчанию: ${JOBS})
      --no-build         Не собирать образ, использовать существующий
      --no-cache         Собирать образ без кеша
      --pull             Обновить базовый образ перед сборкой
      --routes СПИСОК    Какие маршруты разложить в dist/routes:
                         all (по умолчанию) | none | имена через запятую
      --no-routes        Не копировать маршруты
      --addons           Собрать аддоны (make dist-addons)
                         (по умолчанию не собираются)
      --appimage         Собрать образ AppImage (по умолчанию не собирается)
  -h, --help             Показать эту справку

Переменные окружения: RRS_DOCKER_IMAGE, RRS_DOCKERFILE, RRS_BUILD_TYPE,
RRS_JOBS, RRS_BUILD_DIR, RRS_ROUTES_SRC, RRS_ROUTES, RRS_ADDONS, RRS_APPIMAGE,
VSG_VERSION, VSGXCHANGE_VERSION, VSGIMGUI_VERSION, KTX_VERSION, DOCKER.

Примечание: штатный docker build (без BuildKit) не учитывает значения ARG в
ключе кеша. Если меняете версии зависимостей через переменные окружения,
запускайте с --no-cache.
EOF
}

# --- Разбор аргументов ----------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
      -i | --image)        IMAGE="$2"; shift 2 ;;
      -t | --build-type)   BUILD_TYPE="$2"; shift 2 ;;
      -j | --jobs)         JOBS="$2"; shift 2 ;;
      --no-build)          DO_BUILD=0; shift ;;
      --deps-only)         DEPS_ONLY=1; shift ;;
      --no-cache)          NO_CACHE=1; shift ;;
      --pull)              PULL=1; shift ;;
      --routes)            ROUTES="$2"; shift 2 ;;
      --no-routes)         ROUTES="none"; shift ;;
      --addons)            ADDONS=1; shift ;;
      --appimage)          APPIMAGE=1; shift ;;
      -h | --help)         usage; exit 0 ;;
      *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# --- Проверки -------------------------------------------------------------
if ! command -v "${DOCKER_BIN}" >/dev/null 2>&1; then
    echo "Ошибка: не найден docker (${DOCKER_BIN}). Установите Docker и повторите." >&2
    exit 1
fi

if ! "${DOCKER_BIN}" info >/dev/null 2>&1; then
    echo "Ошибка: демон Docker недоступен (нет прав или не запущен)." >&2
    exit 1
fi

# Имя файла сборки образа; версия Убунту указана в самом имени
DOCKERFILE="${RRS_DOCKERFILE:-${ROOT_DIR}/Dockerfile.ubuntu26.04}"

if [[ ! -f "${DOCKERFILE}" ]]; then
    echo "Ошибка: не найден ${DOCKERFILE}" >&2
    exit 1
fi

if [[ ! "$BUILD_TYPE" =~ ^(Release|RelWithDebInfo|Debug|MinSizeRel)$ ]]; then
    echo "Ошибка: неверный тип сборки '${BUILD_TYPE}'" >&2
    exit 2
fi

if [[ ! -d "${ROUTES_SRC}" ]]; then
    echo "ВНИМАНИЕ: каталог маршрутов ${ROUTES_SRC} не найден — маршруты пропущены." >&2
fi

# --- Сборка образа зависимостей -------------------------------------------
if [[ "$DO_BUILD" -eq 1 ]]; then
    echo "==> Сборка образа зависимостей '${IMAGE}' (тип сборки: ${BUILD_TYPE}, задач: ${JOBS})"

    BUILD_ARGS=(
      --file "${DOCKERFILE}"
      --build-arg "BUILD_TYPE=${BUILD_TYPE}"
      --build-arg "JOBS=${JOBS}"
      --build-arg "VSG_REPO=${VSG_REPO}"
      --build-arg "VSG_VERSION=${VSG_VERSION}"
      --build-arg "VSGXCHANGE_REPO=${VSGXCHANGE_REPO}"
      --build-arg "VSGXCHANGE_VERSION=${VSGXCHANGE_VERSION}"
      --build-arg "VSGIMGUI_REPO=${VSGIMGUI_REPO}"
      --build-arg "VSGIMGUI_VERSION=${VSGIMGUI_VERSION}"
      --build-arg "KTX_REPO=${KTX_REPO}"
      --build-arg "KTX_VERSION=${KTX_VERSION}"
    )

    if [[ "$NO_CACHE" -eq 1 ]]; then BUILD_ARGS+=(--no-cache); fi
    if [[ "$PULL" -eq 1 ]]; then BUILD_ARGS+=(--pull); fi

    BUILD_ARGS=(--tag "${IMAGE}" "${BUILD_ARGS[@]}")

    "${DOCKER_BIN}" build "${BUILD_ARGS[@]}" "${ROOT_DIR}"
    echo "==> Образ собран: ${IMAGE}"
else
    echo "==> Пропуск сборки образа (--no-build), используется '${IMAGE}'"
    if ! "${DOCKER_BIN}" image inspect "${IMAGE}" >/dev/null 2>&1; then
        echo "Ошибка: образ '${IMAGE}' не найден." >&2
        exit 1
    fi
fi

if [[ "$DEPS_ONLY" -eq 1 ]]; then
    echo
    echo "==> Готово: собран только образ зависимостей (${IMAGE})."
    echo "    Полная сборка: ${0}"
    exit 0
fi

# --- Сборка прямо в рабочей папке ------------------------------------------
# Папка проекта монтируется как /src/rrs, контейнер работает под текущим
# пользователем — файлы dist/ и appimage/ создаются сразу с нужным владельцем.
echo "==> Сборка в ${ROOT_DIR} (монтируется как /src/rrs)"

MAKE_ARGS=(
  --no-print-directory
  -C /src/rrs
  -f scripts/Makefile.linux
  "BUILD_TYPE=${BUILD_TYPE}"
  "JOBS=${JOBS}"
  "ROUTES=${ROUTES}"
  "ROUTES_SRC=${ROUTES_SRC}"
  "BUILD_DIR=/src/rrs/${BUILD_DIR}"
  dist
)
if [[ "$ADDONS" -eq 1 ]]; then
    MAKE_ARGS+=(dist-addons)
fi
if [[ "$APPIMAGE" -eq 1 ]]; then
    MAKE_ARGS+=(appimage)
fi

"${DOCKER_BIN}" run --rm \
    --user "$(id -u):$(id -g)" \
    --volume "${ROOT_DIR}:/src/rrs" \
    --workdir /src/rrs \
    --env "HOME=/tmp" \
    --env "APPIMAGE_EXTRACT_AND_RUN=1" \
    "${IMAGE}" \
    make "${MAKE_ARGS[@]}"

# --- Проверка результата --------------------------------------------------
echo
if [[ ! -d "${ROOT_DIR}/dist" ]]; then
    echo "Ошибка: каталог dist не создан — сборка не удалась." >&2
    exit 1
fi

if [[ "$ADDONS" -eq 1 ]]; then
    if [[ -d "${ROOT_DIR}/dist/modules" ]]; then
        echo "==> Аддоны в dist/modules: $(ls "${ROOT_DIR}/dist/modules" | sort | tr '\n' ' ')"
    else
        echo "ВНИМАНИЕ: аддоны запрошены (--addons), но каталога dist/modules нет." >&2
    fi
fi

if [[ "$APPIMAGE" -eq 1 ]]; then
    if ! find "${ROOT_DIR}/appimage" -maxdepth 1 -name '*.AppImage' -print -quit 2>/dev/null | grep -q .; then
        echo "ВНИМАНИЕ: образ AppImage запрошен (--appimage), но не найден в appimage/." >&2
    fi
fi

if [[ -d "${ROOT_DIR}/dist/routes" ]]; then
    echo "==> Маршруты в dist/routes: $(ls "${ROOT_DIR}/dist/routes" | sort | tr '\n' ' ')"
fi

echo "    Пример: ${ROOT_DIR}/dist/bin/launcher (или иной исполняемый файл из bin)"
echo "==> Готово. Результат сборки: ${ROOT_DIR}/dist"