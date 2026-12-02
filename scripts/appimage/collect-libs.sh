#!/bin/bash
# collect-libs.sh <AppDir> [каталог плагинов Qt]
#
# Наполняет образ системными зависимостями:
#   1. переносит плагины Qt (платформенные, стили, форматы изображений) в
#      <AppDir>/usr/plugins — без них Qt не находит xcb и не стартует;
#   2. обходит все исполняемые файлы и библиотеки AppDir, спрашивает у ldd их
#      зависимости и копирует недостающие в <AppDir>/usr/lib.
#
# Системный glibc и динамический загрузчик в образ не входят: они берутся из
# системы, на которой запущен AppImage (иначе образ работал бы только на одном
# семействе дистрибутивов). Всё остальное — libstdc++, libgcc_s, Vulkan,
# OpenGL, X11/Wayland, xcb — упаковывается.
#
# Библиотеки, которые уже есть в <AppDir>/lib (зависимости RRS из .deps),
# повторно не копируются.
set -euo pipefail

appdir="${1:?укажите каталог AppDir}"
qt_plugins_src="${2:-}"

libdir="$appdir/usr/lib"
plugdir="$appdir/usr/plugins"
mkdir -p "$libdir" "$plugdir"

# Никогда не упаковывается: glibc, загрузчик, NSS-модули и посторонние
# перехватчики вроде libproxychains (попадают в вывод ldd из-за LD_PRELOAD).
exclude_re='^(linux-vdso|linux-gate|ld-linux|ld64|libc\.so|libm\.so|libpthread\.so|libdl\.so|librt\.so|libresolv\.so|libnss_|libmvec\.so|libanl\.so|libutil\.so|libBrokenLocale\.so|libthread_db\.so|libproxychains)'

copied=0
glibc_skipped=0
already=0
broken=0

# Копирует библиотеку вместе с её настоящим файлом: ldd часто сообщает путь
# через символическую ссылку (libGL.so.1 -> libGL.so.1.7.0), и без цели ссылки
# в образе останется битая ссылка.
copy_lib() {
    local path="$1" base real
    [ -f "$path" ] || return 0
    base="$(basename "$path")"
    if [[ "$base" =~ $exclude_re ]]; then
        glibc_skipped=$((glibc_skipped + 1))
        return 0
    fi
    if [ -e "$libdir/$base" ] || [ -e "$appdir/lib/$base" ]; then
        already=$((already + 1))
        return 0
    fi
    real="$(realpath "$path")"
    cp -a "$real" "$libdir/$(basename "$real")"
    if [ "$(basename "$real")" != "$base" ]; then
        ln -sf "$(basename "$real")" "$libdir/$base"
    fi
    copied=$((copied + 1))
}

# Обходит файлы каталога и складывает их в массив files.
collect_files() {
    local dir="$1" f
    [ -d "$dir" ] || return 0
    while IFS= read -r f; do
        files+=("$f")
    done < <(find "$dir" -type f)
}

# Зависимости одного файла: только реально найденные (not found пропускаются,
# но файл попадает в счётчик broken).
# Библиотеки самого образа (lib, usr/lib) видны через LD_LIBRARY_PATH, иначе
# ldd сообщил бы о неразрешённых зависимостях там, где они есть.
scan_file() {
    local f="$1" out dep
    out="$(LD_LIBRARY_PATH="$appdir/lib:$libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        ldd "$f" 2>/dev/null || true)"
    if grep -q 'not found' <<< "$out"; then
        echo "  ПРЕДУПРЕЖДЕНИЕ: есть неразрешённые зависимости: $f" >&2
        broken=$((broken + 1))
    fi
    while read -r dep; do
        [ -n "$dep" ] && copy_lib "$dep"
    done < <(awk '/=> \// {print $3} /^[[:space:]]*\// {print $1}' <<< "$out")
}

# --- Плагины Qt ------------------------------------------------------------
if [ -n "$qt_plugins_src" ] && [ -d "$qt_plugins_src" ]; then
    for dir in platforms styles imageformats iconengines platformthemes tls \
        networkinformation xcbglintegrations wayland-decoration-client \
        wayland-shell-integration egldeviceintegrations; do
        if [ -d "$qt_plugins_src/$dir" ]; then
            mkdir -p "$plugdir/$dir"
            cp -a "$qt_plugins_src/$dir/." "$plugdir/$dir/"
        fi
    done
    echo "Плагины Qt: $qt_plugins_src -> $plugdir"
else
    echo "ПРЕДУПРЕЖДЕНИЕ: каталог плагинов Qt не найден (${qt_plugins_src:-пусто}), плагины Qt не упакованы" >&2
fi

# --- Зависимости бинарников, модулей и плагинов ----------------------------
files=()
for dir in bin lib modules plugins usr/plugins; do
    collect_files "$appdir/$dir"
done

echo "Просмотрено файлов: ${#files[@]}"
for f in ${files[@]+"${files[@]}"}; do
    scan_file "$f"
done

echo "Библиотеки: скопировано — $copied, уже были — $already, пропущено (glibc) — $glibc_skipped"
if [ "$broken" -gt 0 ]; then
    echo "Файлов с неразрешёнными зависимостями: $broken" >&2
fi