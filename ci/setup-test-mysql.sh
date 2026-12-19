#!/usr/bin/env bash
# The Ubuntu GitHub-hosted runner has its own disposable, preinstalled MySQL.
set -euo pipefail
: "${GITHUB_ENV:?This script is for a disposable GitHub runner}"
sudo systemctl start mysql
password="$(openssl rand -hex 24)"
echo "::add-mask::$password"
sudo mysql -uroot -proot <<SQL
CREATE DATABASE cloverreports_ci CHARACTER SET utf8mb4;
CREATE USER 'cloverreports_ci'@'127.0.0.1' IDENTIFIED BY '$password';
GRANT ALL ON cloverreports_ci.* TO 'cloverreports_ci'@'127.0.0.1';
SQL
printf 'CLOVERREPORTS_TEST_MYSQL_PASSWORD=%s\n' "$password" >> "$GITHUB_ENV"
