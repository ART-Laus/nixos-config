# home/features/desktop/password-manager/sync.nix
# Ручная двусторонняя передача KDBX с защитой от тихой перезаписи,
# версионированные бэкапы и интерактивная настройка WebDAV-учётных данных.
{ config, lib, pkgs, ... }:
let
  cfg = config.artlaus.desktop.passwordManager;
  py = pkgs.python3;

  syncPy = pkgs.writeText "passwords-sync.py" ''
    import argparse
    import fcntl
    import hashlib
    import json
    import os
    import subprocess
    import sys
    import tempfile
    import time
    from pathlib import Path

    VAULT_DIR = Path(os.environ["PM_VAULT_DIR"])
    DB_NAME = os.environ["PM_DATABASE_NAME"]
    STATE_DIR = Path(os.environ["PM_STATE_DIR"])
    URL = os.environ["PM_WEBDAV_URL"]
    CLIENT = Path(os.environ["PM_WEBDAV_CLIENT"])
    BACKUP_DIR = Path(os.environ["PM_BACKUP_DIR"])
    BACKUP_MOUNT = Path(os.environ["PM_BACKUP_MOUNT"])
    RETENTION = int(os.environ["PM_BACKUP_RETENTION"])
    CURL = os.environ.get("PM_CURL", "curl")
    MOUNTPOINT = os.environ.get("PM_MOUNTPOINT", "mountpoint")

    LOCAL = VAULT_DIR / DB_NAME
    STATE_FILE = STATE_DIR / "sync-state.json"
    LOCK_FILE = STATE_DIR / "sync.lock"
    CONFLICT_DIR = STATE_DIR / "conflicts"
    STEM = Path(DB_NAME).stem


    def die(message):
        print("ОШИБКА: " + message, file=sys.stderr)
        sys.exit(1)


    def ensure_dirs():
        for path in (VAULT_DIR, STATE_DIR, CONFLICT_DIR):
            path.mkdir(parents=True, mode=0o700, exist_ok=True)
            os.chmod(path, 0o700)


    def sha_bytes(data):
        return hashlib.sha256(data).hexdigest()


    def sha_file(path):
        digest = hashlib.sha256()
        with path.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        return digest.hexdigest()


    def read_local():
        if not LOCAL.is_file():
            return None
        os.chmod(LOCAL, 0o600)
        return LOCAL.read_bytes()


    def write_atomic(data, destination):
        ensure_dirs()
        fd, tmp_name = tempfile.mkstemp(prefix="." + destination.name + ".", dir=str(destination.parent))
        os.close(fd)
        tmp = Path(tmp_name)
        try:
            with tmp.open("wb") as handle:
                handle.write(data)
                handle.flush()
                os.fsync(handle.fileno())
            os.chmod(tmp, 0o600)
            os.replace(tmp, destination)
        finally:
            if tmp.exists():
                tmp.unlink()


    def load_state():
        if not STATE_FILE.is_file():
            return None
        try:
            data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
            value = data.get("sha256")
            if isinstance(value, str) and len(value) == 64:
                return value
        except (OSError, ValueError, AttributeError):
            pass
        return None


    def save_state(sha):
        ensure_dirs()
        payload = {
            "version": 1,
            "sha256": sha,
            "updated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        }
        write_atomic((json.dumps(payload, indent=2) + "\n").encode("utf-8"), STATE_FILE)


    def check_client():
        if not CLIENT.is_file():
            die("нет файла учётных данных " + str(CLIENT) + "; запустите passwords-setup-auth")
        mode = CLIENT.stat().st_mode
        if mode & 0o077:
            os.chmod(CLIENT, 0o600)
            print("ВНИМАНИЕ: права на " + str(CLIENT) + " были ужесточены до 0600", file=sys.stderr)


    def curl_call(extra):
        cmd = [
            CURL,
            "--silent",
            "--show-error",
            "--config", str(CLIENT),
            "--proto", "=https",
            "--proto-redir", "=https",
            "--connect-timeout", "10",
            "--max-time", "120",
            "--write-out", "%{http_code}",
        ] + extra
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
        except OSError as error:
            die("не удалось запустить curl: " + str(error))
        return result.stdout.strip(), result.stderr.strip(), result.returncode


    def remote_get():
        fd, tmp_name = tempfile.mkstemp(prefix="remote-", dir=str(STATE_DIR))
        os.close(fd)
        tmp = Path(tmp_name)
        os.chmod(tmp, 0o600)
        code, error, _ = curl_call(["--output", str(tmp), URL])
        if code == "404":
            tmp.unlink(missing_ok=True)
            return None
        if code != "200":
            tmp.unlink(missing_ok=True)
            die("GET удалённой базы не удался (HTTP " + code + "): " + error)
        return tmp


    def remote_put(data):
        fd, tmp_name = tempfile.mkstemp(prefix="upload-", dir=str(STATE_DIR))
        os.close(fd)
        tmp = Path(tmp_name)
        try:
            with tmp.open("wb") as handle:
                handle.write(data)
                handle.flush()
                os.fsync(handle.fileno())
            os.chmod(tmp, 0o600)
            code, error, _ = curl_call([
                "--upload-file", str(tmp),
                "--header", "Content-Type: application/octet-stream",
                URL,
            ])
            if code not in ("200", "201", "204"):
                die("PUT удалённой базы не удался (HTTP " + code + "): " + error)
        finally:
            tmp.unlink(missing_ok=True)


    def remote_hash(tmp):
        return sha_file(tmp) if tmp is not None else None


    def stamp():
        return time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-" + format(time.time_ns() % 1000000000, "09d")


    def save_conflict(local_data, remote_data):
        ensure_dirs()
        tag = stamp()
        paths = []
        if local_data is not None:
            destination = CONFLICT_DIR / (tag + "-local.kdbx")
            write_atomic(local_data, destination)
            paths.append(destination)
        if remote_data is not None:
            destination = CONFLICT_DIR / (tag + "-remote.kdbx")
            write_atomic(remote_data, destination)
            paths.append(destination)
        info = (
            "Обнаружен конфликт. Файлы сохранены без перезаписи:\n"
            + "  local sha256=" + (sha_bytes(local_data) if local_data is not None else "нет") + "\n"
            + "  remote sha256=" + (sha_bytes(remote_data) if remote_data is not None else "нет") + "\n"
            + "Решите вручную, какую запись оставить, затем повторите push или pull.\n"
        )
        write_atomic(info.encode("utf-8"), CONFLICT_DIR / (tag + "-info.txt"))
        for path in paths:
            print("КОНФЛИКТ: " + str(path))


    def short(sha):
        return sha[:12] if sha else "нет"


    def classify(local_sha, remote_sha, base):
        if local_sha is None and remote_sha is None:
            return "базы нет ни локально, ни удалённо"
        if base is None:
            if local_sha is not None and remote_sha is not None:
                return "конфликт: база есть на обеих сторонах, но baseline отсутствует" if local_sha != remote_sha else "совпадают, baseline отсутствует"
            if local_sha is not None:
                return "только локальная база — можно push"
            return "только удалённая база — можно pull"
        if local_sha == remote_sha == base:
            return "синхронизировано"
        if remote_sha == base and local_sha != base:
            return "локальные изменения — можно push"
        if local_sha == base and remote_sha != base:
            return "удалённые изменения — можно pull"
        if local_sha == remote_sha:
            return "обе стороны изменились одинаково — нужно обновить baseline"
        return "конфликт: обе стороны изменились по-разному"


    def cmd_status(_args):
        local_data = read_local()
        local_sha = sha_bytes(local_data) if local_data is not None else None
        remote_tmp = remote_get()
        remote_sha = remote_hash(remote_tmp)
        base = load_state()
        print("локальная: " + short(local_sha))
        print("удалённая: " + short(remote_sha))
        print("baseline:  " + short(base))
        print("состояние: " + classify(local_sha, remote_sha, base))
        if remote_tmp is not None:
            remote_tmp.unlink(missing_ok=True)


    def cmd_pull(_args):
        local_data = read_local()
        local_sha = sha_bytes(local_data) if local_data is not None else None
        remote_tmp = remote_get()
        if remote_tmp is None:
            die("удалённой базы нет; нечего тянуть")
        remote_data = remote_tmp.read_bytes()
        remote_tmp.unlink(missing_ok=True)
        remote_sha = sha_bytes(remote_data)
        base = load_state()

        if local_sha == remote_sha:
            if base != remote_sha:
                save_state(remote_sha)
                print("baseline обновлён: " + short(remote_sha))
            else:
                print("уже синхронизировано: " + short(remote_sha))
            return

        if base is None:
            if local_data is not None:
                save_conflict(local_data, remote_data)
                die("baseline отсутствует, а базы различаются — автообъединение запрещено")
        elif local_sha is not None and local_sha != base:
            if remote_sha == base:
                die("локальная база изменена, удалённая нет — сначала push")
            save_conflict(local_data, remote_data)
            die("обе стороны изменились — автообъединение запрещено")

        write_atomic(remote_data, LOCAL)
        save_state(remote_sha)
        print("получено с сервера: " + short(remote_sha))


    def cmd_push(_args):
        local_data = read_local()
        if local_data is None:
            die("локальной базы нет; нечего отправлять")
        local_sha = sha_bytes(local_data)
        remote_tmp = remote_get()
        remote_data = remote_tmp.read_bytes() if remote_tmp is not None else None
        remote_sha = remote_hash(remote_tmp)
        if remote_tmp is not None:
            remote_tmp.unlink(missing_ok=True)
        base = load_state()

        if local_sha == remote_sha:
            if base != local_sha:
                save_state(local_sha)
                print("baseline обновлён: " + short(local_sha))
            else:
                print("уже синхронизировано: " + short(local_sha))
            return

        if base is None:
            if remote_data is not None:
                save_conflict(local_data, remote_data)
                die("baseline отсутствует, а базы различаются — автообъединение запрещено")
        elif remote_sha == base:
            pass
        elif local_sha == base:
            die("удалённая база изменена — сначала pull")
        else:
            save_conflict(local_data, remote_data)
            die("обе стороны изменились — автообъединение запрещено")

        remote_put(local_data)
        verification = remote_get()
        verified = remote_hash(verification)
        if verification is not None:
            verification.unlink(missing_ok=True)
        if verified != local_sha:
            save_conflict(local_data, None)
            die("проверка после PUT не совпала; сервер сохранил предыдущую версию")
        save_state(local_sha)
        print("отправлено на сервер: " + short(local_sha))


    def cmd_backup(_args):
        if RETENTION < 1:
            die("retention должен быть >= 1")
        try:
            mounted = subprocess.run([MOUNTPOINT, "-q", str(BACKUP_MOUNT)], check=False).returncode == 0
        except OSError as error:
            die("не удалось проверить монтирование: " + str(error))
        if not mounted:
            print("ПРОПУЩЕНО: " + str(BACKUP_MOUNT) + " не смонтирован")
            return
        local_data = read_local()
        if local_data is None:
            die("локальной базы нет; нечего бэкапить")
        BACKUP_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)
        os.chmod(BACKUP_DIR, 0o700)
        digest = sha_bytes(local_data)
        name = STEM + "-" + stamp() + "-" + digest[:12] + ".kdbx"
        destination = BACKUP_DIR / name
        fd = os.open(str(destination), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(local_data)
            handle.flush()
            os.fsync(handle.fileno())
        index_path = BACKUP_DIR / "index.log"
        with index_path.open("a", encoding="utf-8") as log:
            log.write(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()) + " " + name + " sha256=" + digest + "\n")
        os.chmod(index_path, 0o600)
        print("создан бэкап: " + str(destination))

        backups = sorted(
            [path for path in BACKUP_DIR.glob(STEM + "-*.kdbx") if path.is_file()],
            key=lambda path: path.stat().st_mtime,
            reverse=True,
        )
        for old in backups[RETENTION:]:
            old.unlink()
            print("удалён старый бэкап по retention: " + old.name)
        print("актуальных копий: " + str(min(len(backups), RETENTION)))


    def cmd_verify_backup(_args):
        if not BACKUP_DIR.is_dir():
            die("каталог бэкапов не существует: " + str(BACKUP_DIR))
        backups = sorted([path for path in BACKUP_DIR.glob(STEM + "-*.kdbx") if path.is_file()])
        if not backups:
            die("бэкапы не найдены")
        bad = 0
        for path in backups:
            actual = sha_file(path)
            expected = path.stem.rsplit("-", 1)[-1]
            if actual.startswith(expected):
                print("OK   " + path.name)
            else:
                print("ПЛОХО " + path.name)
                bad += 1
        if bad:
            die("повреждённых копий: " + str(bad))
        print("проверено копий: " + str(len(backups)))


    def build_parser():
        parser = argparse.ArgumentParser(description="Ручная синхронизация и бэкап базы паролей")
        sub = parser.add_subparsers(dest="command", required=True)
        sub.add_parser("status", help="показать состояние без изменений")
        sub.add_parser("pull", help="безопасно получить базу с сервера")
        sub.add_parser("push", help="безопасно отправить базу на сервер")
        sub.add_parser("backup", help="создать версионированный бэкап на внешний диск")
        sub.add_parser("verify-backup", help="проверить целостность бэкапов")
        return parser


    def main():
        args = build_parser().parse_args()
        ensure_dirs()
        with LOCK_FILE.open("a+") as lock:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
            if args.command in ("status", "pull", "push"):
                check_client()
            {
                "status": cmd_status,
                "pull": cmd_pull,
                "push": cmd_push,
                "backup": cmd_backup,
                "verify-backup": cmd_verify_backup,
            }[args.command](args)


    if __name__ == "__main__":
        main()
  '';

  authPy = pkgs.writeText "passwords-setup-auth.py" ''
    import argparse
    import getpass
    import os
    import re
    from pathlib import Path

    import bcrypt

    HTPASSWD = Path(os.environ["PM_HTPASSWD_FILE"])
    CLIENT = Path(os.environ["PM_WEBDAV_CLIENT"])


    def die(message):
        print("ОШИБКА: " + message)
        raise SystemExit(1)


    def curl_quote(value):
        return "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""


    def write_exclusive(path, mode, data):
        fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())


    def main():
        parser = argparse.ArgumentParser(description="Интерактивная настройка учётных данных WebDAV")
        parser.add_argument("--force", action="store_true", help="перезаписать существующие файлы")
        args = parser.parse_args()

        for parent in {HTPASSWD.parent, CLIENT.parent}:
            parent.mkdir(parents=True, mode=0o700, exist_ok=True)
            os.chmod(parent, 0o700)

        if not args.force:
            for path in (HTPASSWD, CLIENT):
                if path.exists():
                    die("файл уже существует: " + str(path) + "; удалите его вручную или используйте --force")

        user = input("Имя пользователя WebDAV: ").strip()
        if not re.fullmatch(r"[A-Za-z0-9._-]+", user):
            die("имя пользователя может содержать только латиницу, цифры и . _ -")

        password = getpass.getpass("Пароль WebDAV: ")
        if not password:
            die("пароль не может быть пустым")
        if "\n" in password or "\r" in password or "\x00" in password:
            die("пароль содержит недопустимые символы")
        confirmation = getpass.getpass("Повторите пароль: ")
        if password != confirmation:
            die("пароли не совпадают")

        hashed = bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt(rounds=12)).decode("ascii")
        htpasswd_data = user + ":" + hashed + "\n"
        client_data = "user = " + curl_quote(user + ":" + password) + "\n"

        for path in (HTPASSWD, CLIENT):
            if path.exists() and args.force:
                path.unlink()
        write_exclusive(HTPASSWD, 0o600, htpasswd_data.encode("utf-8"))
        write_exclusive(CLIENT, 0o600, client_data.encode("utf-8"))
        os.chmod(HTPASSWD, 0o600)
        os.chmod(CLIENT, 0o600)
        print("создано: " + str(HTPASSWD))
        print("создано: " + str(CLIENT))
        print("Пароль не выводился на экран и не сохранялся в репозитории.")


    if __name__ == "__main__":
        main()
  '';

  syncBin = pkgs.writeShellScriptBin "passwords-sync" ''
    export PM_VAULT_DIR=${lib.escapeShellArg cfg.vaultDir}
    export PM_DATABASE_NAME=${lib.escapeShellArg cfg.databaseName}
    export PM_STATE_DIR=${lib.escapeShellArg cfg.stateDir}
    export PM_WEBDAV_URL=${lib.escapeShellArg cfg.webdavUrl}
    export PM_WEBDAV_CLIENT=${lib.escapeShellArg cfg.webdavClientFile}
    export PM_BACKUP_DIR=${lib.escapeShellArg cfg.backupDir}
    export PM_BACKUP_MOUNT=${lib.escapeShellArg cfg.backupMount}
    export PM_BACKUP_RETENTION=${toString cfg.backupRetention}
    export PM_CURL=${pkgs.curl}/bin/curl
    export PM_MOUNTPOINT=${pkgs.util-linux}/bin/mountpoint
    exec ${py}/bin/python ${syncPy} "$@"
  '';

  authBin = pkgs.writeShellScriptBin "passwords-setup-auth" ''
    export PM_HTPASSWD_FILE=${lib.escapeShellArg cfg.htpasswdFile}
    export PM_WEBDAV_CLIENT=${lib.escapeShellArg cfg.webdavClientFile}
    export PATH=${py.withPackages (p: [ p.bcrypt ])}/bin:${pkgs.coreutils}/bin:$PATH
    exec ${py.withPackages (p: [ p.bcrypt ])}/bin/python ${authPy} "$@"
  '';
in
{
  config = lib.mkIf cfg.enable {
    home.packages = [ syncBin authBin ];
  };
}
