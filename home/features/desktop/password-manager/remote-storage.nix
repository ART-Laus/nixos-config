# home/features/desktop/password-manager/remote-storage.nix
# Минимальный WsgiDAV-сервер: только KDBX, Basic-auth из внешнего htpasswd,
# архивирование каждой загрузки до перезаписи. Слушает только 127.0.0.1.
{ config, lib, pkgs, ... }:
let
  cfg = config.artlaus.desktop.passwordManager;
  py = pkgs.python3.withPackages (p: with p; [ wsgidav cheroot bcrypt ]);

  serverPy = pkgs.writeText "password-manager-webdav.py" ''
    import fcntl
    import hashlib
    import io
    import os
    import time
    from pathlib import Path

    import bcrypt
    from cheroot.wsgi import Server as CherootServer
    from wsgidav.default_conf import DEFAULT_CONFIG
    from wsgidav.dc.base_dc import BaseDomainController
    from wsgidav.http_authenticator import HTTPAuthenticator
    from wsgidav.mw.base_mw import BaseMiddleware
    from wsgidav.wsgidav_app import WsgiDAVApp

    VAULT_DIR = Path(os.environ["PM_VAULT_DIR"])
    DB_NAME = os.environ["PM_DATABASE_NAME"]
    HTPASSWD = Path(os.environ["PM_HTPASSWD_FILE"])
    STATE_DIR = Path(os.environ["PM_STATE_DIR"])
    PORT = int(os.environ["PM_WEBDAV_PORT"])
    REALM = "Orpheus password vault"
    MOUNT_PATH = "/vault"
    VERSIONS_DIR = STATE_DIR / "versions"
    LOCK_FILE = STATE_DIR / "webdav.lock"
    LOG_FILE = STATE_DIR / "webdav.log"


    def log(message):
        try:
            STATE_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)
            with LOG_FILE.open("a", encoding="utf-8") as handle:
                handle.write(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()) + " " + message + "\n")
        except OSError:
            pass


    class HtpasswdDomainController(BaseDomainController):
        """Basic-авторизация из bcrypt-htpasswd. Пароль нигде не логируется."""

        def get_domain_realm(self, path_info, environ):
            return REALM

        def require_authentication(self, realm, environ):
            return True

        def supports_http_digest_auth(self):
            # bcrypt-хеш нельзя превратить в MD5 A1 для digest,
            # поэтому намеренно используем только Basic поверх HTTPS.
            return False

        def basic_auth_user(self, realm, user_name, password, environ):
            try:
                lines = HTPASSWD.read_text(encoding="utf-8").splitlines()
            except OSError:
                log("htpasswd недоступен")
                return False

            for line in lines:
                if ":" not in line:
                    continue
                user, hashed = line.split(":", 1)
                if user != user_name:
                    continue
                try:
                    ok = bcrypt.checkpw(password.encode("utf-8"), hashed.strip().encode("utf-8"))
                except (ValueError, TypeError):
                    ok = False
                if ok:
                    environ["wsgidav.auth.roles"] = ("editor",)
                    environ["wsgidav.auth.permissions"] = ("browse_dir", "edit_resource")
                    return True
            return False


    class VaultOnlyMiddleware(BaseMiddleware):
        """Пропускает только саму базу и каталог монтирования для WebDAV-обнаружения."""

        ALLOWED_PATHS = {"/", MOUNT_PATH, "/" + DB_NAME, MOUNT_PATH + "/" + DB_NAME}
        ALLOWED_METHODS = {"OPTIONS", "PROPFIND", "GET", "HEAD", "PUT", "LOCK", "UNLOCK"}

        def __call__(self, environ, start_response):
            method = environ.get("REQUEST_METHOD", "").upper()
            path = environ.get("PATH_INFO", "")
            normalized = path.rstrip("/") or "/"
            if path == "*" and method == "OPTIONS":
                return self.next_app(environ, start_response)
            if normalized not in self.ALLOWED_PATHS:
                start_response("404 Not Found", [("Content-Length", "0")])
                return [b""]
            if method not in self.ALLOWED_METHODS:
                start_response("405 Method Not Allowed", [("Content-Length", "0")])
                return [b""]
            return self.next_app(environ, start_response)


    class VersioningMiddleware(BaseMiddleware):
        """Перед PUT сохраняет текущую версию базы в state/versions."""

        def __call__(self, environ, start_response):
            method = environ.get("REQUEST_METHOD", "").upper()
            path = environ.get("PATH_INFO", "").strip("/")
            expected = (DB_NAME, MOUNT_PATH.strip("/") + "/" + DB_NAME)

            if method != "PUT" or path not in expected:
                return self.next_app(environ, start_response)

            target = VAULT_DIR / DB_NAME
            with LOCK_FILE.open("a+") as lock:
                fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
                if target.is_file():
                    self._archive(target)
                body = environ.get("wsgi.input").read()
                environ["wsgi.input"] = io.BytesIO(body)
                digest = hashlib.sha256(body).hexdigest()

                captured = {}

                def wrapped_start(status, headers, exc_info=None):
                    captured["status"] = status
                    return start_response(status, headers, exc_info)

                response = b"".join(self.next_app(environ, wrapped_start))
                log("PUT " + DB_NAME + " sha256=" + digest + " status=" + captured.get("status", "?"))
                return [response]

        def _archive(self, target):
            VERSIONS_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)
            current = target.read_bytes()
            digest = hashlib.sha256(current).hexdigest()
            stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-" + format(time.time_ns() % 1000000000, "09d")
            name = DB_NAME + "." + stamp + "." + digest[:12] + ".kdbx"
            destination = VERSIONS_DIR / name
            fd = os.open(str(destination), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "wb") as handle:
                handle.write(current)
                handle.flush()
                os.fsync(handle.fileno())
            log("ARCHIVE " + name)


    STATE_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)
    VERSIONS_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)
    VAULT_DIR.mkdir(parents=True, mode=0o700, exist_ok=True)

    stack = list(DEFAULT_CONFIG["middleware_stack"])
    stack.insert(stack.index(HTTPAuthenticator) + 1, VaultOnlyMiddleware)
    stack.insert(stack.index(HTTPAuthenticator) + 2, VersioningMiddleware)

    config = {
        "host": "127.0.0.1",
        "port": PORT,
        "server": "cheroot",
        "server_args": {"numthreads": 4},
        "provider_mapping": {MOUNT_PATH: str(VAULT_DIR)},
        "fs_dav_provider": {"follow_symlinks": False},
        "middleware_stack": stack,
        "http_authenticator": {
            "accept_basic": True,
            "accept_digest": False,
            "default_to_digest": False,
            "domain_controller": HtpasswdDomainController,
        },
        "dir_browser": {"enable": False},
        "property_manager": None,
        "mutable_live_props": [],
        "verbose": 1,
        "logging": {"enable": False},
        "suppress_version_info": True,
    }

    app = WsgiDAVApp(config)
    server = CherootServer(
        (config["host"], config["port"]),
        app,
        numthreads=4,
        server_name="OrpheusPasswordVault",
    )
    log("START port=" + str(PORT))
    try:
        server.start()
    except KeyboardInterrupt:
        pass
    finally:
        server.stop()
    log("STOP")
  '';

  launcher = pkgs.writeShellScriptBin "password-manager-webdav" ''
    exec ${py}/bin/python ${serverPy}
  '';
in
{
  config = lib.mkIf cfg.enable {
    home.packages = [ launcher ];

    systemd.user.services.password-manager-webdav = {
      Unit = {
        Description = "WsgiDAV для базы паролей (только 127.0.0.1)";
      };
      Service = {
        Type = "simple";
        ExecStart = "${launcher}/bin/password-manager-webdav";
        Restart = "on-failure";
        RestartSec = 5;
        UMask = "0077";
        Environment = [
          "PM_VAULT_DIR=${cfg.vaultDir}"
          "PM_DATABASE_NAME=${cfg.databaseName}"
          "PM_HTPASSWD_FILE=${cfg.htpasswdFile}"
          "PM_STATE_DIR=${cfg.stateDir}"
          "PM_WEBDAV_PORT=${toString cfg.webdavPort}"
        ];
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
