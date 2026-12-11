#!/bin/sh
# Keeps Docker Compose deployments in step with their git remotes.
#
# For each repo directory given: fetch its current branch, and when there are new
# commits (or the last deploy didn't finish), fast-forward, rebuild the image
# from scratch (so pip also picks up the newest curl_cffi etc.) and restart the stack.
# A repo whose container is in the middle of a price check is left for the next run.
#
# Usage, e.g. hourly from the server's crontab:
#   47 * * * * /srv/CheckRoyalCaribbeanPrice/scripts/auto-deploy.sh /srv/CheckRoyalCaribbeanPrice /srv/CheckRoyalCarribeanPrice-DiscordBot >> /var/log/crcp-auto-deploy.log 2>&1

say() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

compose() {
    if docker compose version >/dev/null 2>&1; then
        docker compose "$@"
    else
        docker-compose "$@"
    fi
}

deploy() (
    dir=$1
    cd "$dir" || { say "$dir: not found"; exit 1; }
    branch=$(git rev-parse --abbrev-ref HEAD) || { say "$dir: not a git repo"; exit 1; }
    marker="$(git rev-parse --git-dir)/auto-deploy-last-deployed"

    git fetch --quiet origin "$branch" || { say "$dir: git fetch failed"; exit 1; }
    remote=$(git rev-parse "origin/$branch")
    deployed=$(cat "$marker" 2>/dev/null)
    [ "$remote" = "$deployed" ] && exit 0

    if compose top 2>/dev/null | grep -q 'CheckRoyalCaribbeanPrice\.py'; then
        say "$dir: a price check is running; deploying next time"
        exit 0
    fi

    say "$dir: deploying $branch $(git rev-parse --short HEAD) -> $(git rev-parse --short "$remote")"
    git merge --quiet --ff-only "origin/$branch" \
        || { say "$dir: cannot fast-forward (local changes or commits?); fix by hand"; exit 1; }
    compose build --pull --no-cache --quiet || { say "$dir: build failed"; exit 1; }
    compose up -d || { say "$dir: restart failed"; exit 1; }
    echo "$remote" > "$marker"
    docker image prune -f >/dev/null 2>&1
    say "$dir: deployed"
)

main() {
    [ $# -gt 0 ] || { echo "usage: $0 REPO_DIR..." >&2; exit 2; }
    if command -v flock >/dev/null 2>&1; then
        exec 9>"${TMPDIR:-/tmp}/crcp-auto-deploy.lock"
        flock -n 9 || { say "another auto-deploy is running"; exit 0; }
    fi
    status=0
    for dir in "$@"; do
        deploy "$dir" || status=1
    done
    exit $status
}

main "$@"
