#!/usr/bin/env python3
"""Сборка AppImage из готового дистрибутива.

Раньше это был самый длинный рецепт Makefile: проверка appimagetool, сборка
AppDir, вызов collect-libs.sh, подстановка имени цели в AppRun, массив
аргументов appimagetool и режим распаковки при отсутствии FUSE. Здесь тот же
порядок шагов, но обычным python: make остаётся только точкой входа.

Зависимости: bash (collect-libs.sh), cp, sed, chmod, du, appimagetool.
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

# Каталоги, которые исключаются из образа в «лёгком» режиме (APPIMAGE_FULL=0).
FULL_ONLY_DIRS = ("data", "routes")


def run(command: list[str], **kwargs) -> None:
    subprocess.run(command, check=True, **kwargs)


def prepare_appdir(appdir: Path, dist: Path, full: bool) -> None:
    """Собирает AppDir: копия дистрибутива плюс системные библиотеки."""
    print(f"==> Сборка каталога AppImage: {appdir}")
    if appdir.exists():
        shutil.rmtree(appdir)
    appdir.mkdir(parents=True)
    run(["cp", "-a", f"{dist}/.", f"{appdir}/"])

    if not full:
        for name in FULL_ONLY_DIRS:
            target = appdir / name
            if target.exists():
                shutil.rmtree(target)
        print("Образ без данных и маршрутов: data и routes исключены")


def collect_system_libs(appdir: Path, qt_plugins_src: str, root: Path) -> None:
    """Переносит плагины Qt и системные библиотеки в AppDir."""
    script = root / "scripts" / "appimage" / "collect-libs.sh"
    run(["bash", str(script), str(appdir), qt_plugins_src])


def write_desktop_entry(appdir: Path, root: Path, name: str) -> None:
    """Создаёт .desktop: имя файла значка обязано совпадать с полем Icon."""
    source = (root / "scripts" / "appimage" / "RRS.desktop.in").read_text(encoding="utf-8")
    (appdir / f"{name}.desktop").write_text(
        source.replace("@NAME@", name), encoding="utf-8"
    )
    logo = root / "launcher" / "resources" / "images" / "RRS_logo.png"
    run(["cp", "-a", str(logo), str(appdir / f"{name}.png")])


def write_apprun(appdir: Path, root: Path, entry: str) -> None:
    """AppRun: подставляется только имя цели из bin/."""
    source = (root / "scripts" / "appimage" / "AppRun").read_text(encoding="utf-8")
    target = appdir / "AppRun"
    target.write_text(source.replace("@ENTRY@", entry), encoding="utf-8")
    target.chmod(0o755)


def pack(appdir: Path, output: Path, tool: str, arch: str, runtime: str, exclude: str) -> None:
    """Вызывает appimagetool, при необходимости включая режим распаковки."""
    arguments = ["--no-appstream", str(appdir), str(output)]
    if runtime:
        arguments = ["--runtime-file", runtime, *arguments]
    if exclude:
        arguments = ["--exclude-file", exclude, *arguments]

    env = os.environ.copy()
    if not Path("/dev/fuse").exists():
        env["APPIMAGE_EXTRACT_AND_RUN"] = "1"
        print("FUSE недоступен: appimagetool работает в режиме распаковки")

    env["ARCH"] = arch
    print(f"==> Упаковка: {output}")
    subprocess.run([tool, *arguments], check=True, env=env)


def human_size(path: Path) -> str:
    """Размер файла в виде, который печатает du -h."""
    result = subprocess.run(["du", "-h", str(path)], capture_output=True, text=True, check=True)
    return result.stdout.split()[0]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, help="корень исходников RRS")
    parser.add_argument("--dist", required=True, help="каталог дистрибутива")
    parser.add_argument("--appdir", required=True, help="каталог AppDir")
    parser.add_argument("--output", required=True, help="файл образа")
    parser.add_argument("--tool", required=True, help="appimagetool или путь к нему")
    parser.add_argument("--arch", default="x86_64", help="архитектура образа")
    parser.add_argument("--name", default="RRS", help="имя приложения")
    parser.add_argument("--entry", default="launcher", help="цель из bin/ для AppRun")
    parser.add_argument("--full", default="1", help="1 — с данными и маршрутами, 0 — без")
    parser.add_argument("--qt-plugins-src", default="", help="каталог плагинов Qt")
    parser.add_argument("--runtime", default="", help="готовый runtime AppImage")
    parser.add_argument("--exclude", default="", help="файл со списками исключений")
    args = parser.parse_args()

    root = Path(args.root)
    appdir = Path(args.appdir)
    output = Path(args.output)

    # Проверка инструмента до тяжёлой работы: appimagetool ставится средствами
    # системы (см. docs/HOWTOBUILD_Linux.md) и в make не скачивается.
    tool = shutil.which(args.tool) or (args.tool if Path(args.tool).is_file() else None)
    if not tool:
        print(f"ОШИБКА: не найден {args.tool}.", file=sys.stderr)
        print(
            "Установите appimagetool: docs/HOWTOBUILD_Linux.md, раздел «AppImage».",
            file=sys.stderr,
        )
        return 1

    prepare_appdir(appdir, Path(args.dist), args.full == "1")
    # Системные зависимости: плагины Qt и библиотеки, которые нужны бинарникам
    # дистрибутива, но которых нет в dist/lib (Vulkan, OpenGL, X11, xcb и прочее).
    collect_system_libs(appdir, args.qt_plugins_src, root)
    write_desktop_entry(appdir, root, args.name)
    write_apprun(appdir, root, args.entry)
    print(f"AppDir готов: {appdir} (точка входа: bin/{args.entry})")

    output.parent.mkdir(parents=True, exist_ok=True)
    pack(appdir, output, tool, args.arch, args.runtime, args.exclude)
    print(f"Образ готов: {output} ({human_size(output)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())