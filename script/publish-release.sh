#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

build_version=""
cask_git_repo_path=""
repo=""
codesign_identity=""
while test $# -gt 0; do
    case $1 in
        --build-version) build_version="$2"; shift 2;;
        --cask-git-repo-path) cask_git_repo_path="$2"; shift 2;;
        --repo) repo="$2"; shift 2;;
        --codesign-identity) codesign_identity="$2"; shift 2;;
        *) echo "Unknown option $1" > /dev/stderr; exit 1;;
    esac
done

if test -z "$build_version"; then
    echo "--build-version flag is mandatory" > /dev/stderr
    exit 1
fi

if test -n "$cask_git_repo_path" && ! test -d "$cask_git_repo_path"; then
    echo "--cask-git-repo-path must point to existing directory: $cask_git_repo_path" > /dev/stderr
    exit 1
fi

if test -z "$repo"; then
    origin_url=$(git remote get-url origin 2>/dev/null || true)
    if ! repo=$(parse-github-repo "$origin_url"); then
        echo "Failed to determine GitHub owner/repo from origin remote '$origin_url'. Pass --repo <owner/repo>." > /dev/stderr
        exit 1
    fi
fi

if ! [[ "$repo" =~ ^[^/]+/[^/]+$ ]]; then
    echo "Invalid --repo '$repo'; expected <owner>/<repo>" > /dev/stderr
    exit 1
fi

if ! command -v gh > /dev/null 2>&1; then
    echo "gh CLI is required to publish GitHub releases" > /dev/stderr
    exit 1
fi

if test -z "$codesign_identity"; then
    if security find-identity -v -p codesigning | grep -F -q '"aerospace-codesign-certificate"'; then
        codesign_identity="aerospace-codesign-certificate"
    else
        codesign_identity="-"
    fi
fi

./test.sh
./build-release.sh --build-version "$build_version" --codesign-identity "$codesign_identity"

gh release create "v$build_version" \
    "./.release/AeroSpace-v$build_version.zip" \
    --repo "$repo" \
    --target "$(git rev-parse HEAD)" \
    --title "v$build_version" \
    --generate-notes

if test -n "$cask_git_repo_path"; then
    ./script/build-brew-cask.sh \
        --cask-name aerospace \
        --homepage "https://github.com/$repo" \
        --zip-uri "https://github.com/$repo/releases/download/v$build_version/AeroSpace-v$build_version.zip" \
        --build-version "$build_version"

    eval "$cask_git_repo_path/pin.sh"
    cp -r .release/aerospace.rb "$cask_git_repo_path/Casks/aerospace.rb"

    ./script/publish-site.sh
fi
