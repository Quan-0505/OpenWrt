#!/usr/bin/env python3
"""Install only the recipes used by the four firmware targets from OpenWrt-Add."""

import argparse
import re
import shutil
from pathlib import Path

# Several output packages can share one source directory.
REQUIRED = {
    "addition-trans-zh",
    "autocore-arm",
    "autocore-x86",
    "nat6",
    "kmod-fast-classifier",
    "kmod-shortcut-fe-cm",
}
# Keep the matching vendor recipes when supplied by the overlay. OpenWrt may
# also provide these packages. The matrix checks that the selected provider works.
DRIVERS_AND_ZRAM = {"kmod-shortcut-fe", "kmod-r8168", "zram-swap"}
PACKAGE_NAME = re.compile(r"^\s*PKG_NAME\s*:?=\s*([\w.+-]+)\s*(?:#.*)?$", re.M)
PACKAGE = re.compile(r"^\s*define\s+(Package|KernelPackage)/([^\s]+)\s*$", re.M)
BUILD_PACKAGE = re.compile(r"\$\(\s*call\s+(BuildPackage|KernelPackage)\s*,\s*([\w.+-]+)\s*\)")


def recipe_packages(text):
    names = set()
    name = PACKAGE_NAME.search(text)
    if name:
        for variable in ("$(PKG_NAME)", "${PKG_NAME}"):
            text = text.replace(variable, name[1])
    for kind, package in PACKAGE.findall(text) + BUILD_PACKAGE.findall(text):
        if re.fullmatch(r"[\w.+-]+", package):
            names.add(f"kmod-{package}" if kind == "KernelPackage" else package)
    return names


def install(source, base_recipes, lede, destination):
    wanted = REQUIRED | DRIVERS_AND_ZRAM
    providers = {name: [] for name in wanted}
    for recipe in sorted(source.rglob("Makefile")):
        for name in recipe_packages(recipe.read_text(encoding="utf-8", errors="replace")) & wanted:
            providers[name].append(recipe.parent.relative_to(source))

    # These packages were split out or removed from the current additive feed.
    fallback = {
        "addition-trans-zh": base_recipes / "apps/addition-trans-zh",
        "autocore-arm": base_recipes / "apps/autocore-arm",
        "autocore-x86": base_recipes / "apps/autocore-arm",
        "kmod-fast-classifier": lede / "package/qca/shortcut-fe/fast-classifier",
        "kmod-shortcut-fe": lede / "package/qca/shortcut-fe/shortcut-fe",
        "kmod-shortcut-fe-cm": lede / "package/qca/shortcut-fe/shortcut-fe",
    }
    providers = {
        name: [(source / path, Path(path.name)) for path in paths]
        for name, paths in providers.items()
    }
    for name, path in fallback.items():
        recipe = path / "Makefile"
        if not providers[name] and recipe.is_file() and name in recipe_packages(recipe.read_text(encoding="utf-8")):
            providers[name] = [(path, Path(path.name))]

    missing = sorted(name for name in REQUIRED if not providers[name])
    ambiguous = sorted(name for name in wanted if len(providers[name]) > 1)
    if missing or ambiguous:
        if missing:
            print("Missing required recipes: " + ", ".join(missing))
        for name in ambiguous:
            print(f"Multiple recipes for {name}: {', '.join(str(path) for path, _ in providers[name])}")
        raise SystemExit(1)

    recipes = {matches[0] for matches in providers.values() if matches}
    destinations = {path for _, path in recipes}
    if len(destinations) != len(recipes) or Path(".") in destinations or any(
        parent in destinations for recipe in destinations for parent in recipe.parents
    ):
        raise SystemExit("Selected recipes must be in separate package directories")

    for recipe, relative in sorted(recipes):
        print(f"Installing recipe: {recipe.as_posix()} -> {relative.as_posix()}")
        shutil.copytree(recipe, destination / relative, symlinks=True, dirs_exist_ok=True)

    translation = destination / providers["addition-trans-zh"][0][1] / "Makefile"
    # The kernel and firewall implement Broadcom FullCone directly.
    original = translation.read_bytes()
    cleaned = re.sub(rb"[ \t]+\+kmod-nft-fullcone\b", b"", original)
    if cleaned != original:
        translation.write_bytes(cleaned)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("base_recipes", type=Path)
    parser.add_argument("lede", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    install(args.source, args.base_recipes, args.lede, args.destination)
