#!/usr/bin/env bash
# Generic leak check for tracked files and all git history: home paths, private
# network addresses, tailnet names, keys/tokens, e-mail addresses (only the
# project contact is allowed). Extra words of your own: put them one per line in
# scripts/private-words.local.txt (git-ignored). Exit 1 if anything is found.
cd "$(dirname "$0")/.." || exit 2
pat='/home/[a-z]|/Users/[A-Za-z]|\.ts\.net|\btail[0-9a-f]{8,}\b|\b100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+|\b192\.168\.|\b10\.[0-9]+\.[0-9]+\.[0-9]+|BEGIN [A-Z ]*PRIVATE KEY|gh[pous]_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9_-]{24,}|AKIA[0-9A-Z]{16}|Co-Authored-By|Generated with'
[ -f scripts/private-words.local.txt ] && pat="$pat|$(grep -v '^#' scripts/private-words.local.txt | paste -sd'|')"
found=0
git ls-files -z | xargs -0 grep -aEIn -- "$pat" | grep -v '^scripts/scan-private.sh:' && found=1
git log -p --all --format='%an <%ae>%n%s%n%b' -- . ':!scripts/scan-private.sh' | grep -aEn -- "$pat" && found=1
git log --all --format='%ae' | sort -u | grep -v '^hello@builtbytariq.com$' && found=1
# e-mail addresses in files (other than the project contact)
git ls-files -z | xargs -0 grep -aEoIh '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]{2,}' | grep -vx 'hello@builtbytariq.com' && found=1
# picture metadata
for f in $(git ls-files | grep -Ei '\.(png|gif|jpe?g)$'); do strings -n 6 "$f" | grep -Eni 'exif|xmp|gps|comment|author|software' && echo "  ^ in $f" && found=1; done
[ $found = 0 ] && echo "scan-private: clean" || { echo "scan-private: FOUND something (see above)"; exit 1; }
