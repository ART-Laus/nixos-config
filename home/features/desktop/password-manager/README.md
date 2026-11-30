# Подсистема паролей: KeePassXC + KeePassDX + Tailscale

## Что это и что категорически исключено

Одна рабочая база KDBX хранится на десктопе и передаётся на Android **только** через
WebDAV по HTTPS внутри уже существующего Tailscale. **Syncthing, Syncthing-Fork и
любые Syncthing-совместимые демоны не используются и не будут добавляться.**
Tailscale — только приватная сеть; синхронизацией файлов он не занимается.

```text
Android (m32)
  KeePassDX + локальная копия KDBX
  Termux + rclone (ручная передача по WebDAV через Tailscale)
        │ HTTPS, Tailscale, :8443
        ▼
tailscale serve  →  127.0.0.1:3924
        │
        ▼
WsgiDAV: только Passwords.kdbx
        ├─ ~/.local/state/password-manager/versions/   (копия перед каждым PUT)
        └─ desktop: passwords-sync status|push|pull
                      └─ конфликты и baseline (SHA-256)

Независимый бэкап:
  /mnt/Юркин-1ТА/Password-Backups/Passwords-<время>-<sha12>.kdbx
```

## Управляется Nix, а не вручную

- `programs.keepassxc`: нативный `keepassxc` 2.8.0, browser integration, Secret
  Service (`org.freedesktop.secrets`), Wayland/Hyprland, desktop-файл и лаунчер.
- `systemd --user password-manager-webdav`: минимальный WsgiDAV на `127.0.0.1:3924`,
  `mount_path = /vault`, Basic-auth из внешнего bcrypt-htpasswd; пропускаются только
  `/vault/Passwords.kdbx` и каталог `/vault` для WebDAV-обнаружения, архив перед PUT.
- `systemd password-manager-tailscale-serve`: `tailscale serve --bg --https=8443`,
  конфигурация живёт в tailscaled без отдельного CLI-процесса; порты firewall не открываются.
- `systemd --user password-manager-backup.timer`: ежедневный бэкап на внешний диск.
- Хэлперы `passwords-sync`, `passwords-setup-auth`, `keepassxc-vault`.

## Что НЕ хранится в Nix/Git

- **Мастер-пароль KDBX** — только в голове пользователя, вводится вручную в KeePassXC.
- `~/.config/password-manager/webdav.htpasswd` — bcrypt-хеш, режим `0600`.
- `~/.config/password-manager/webdav.client` — curl-config с паролем WebDAV, режим `0600`.
- Содержимое базы, ключевые файлы, токены — ничего из этого не попадает в репозиторий.

## Первоначальная настройка

### 1. Применить конфигурацию

```bash
sudo nixos-rebuild switch --flake /home/artlaus/nixos-config#newbox
```

Host `newbox` уже включает и Home Manager, и новый системный модуль. Для standalone
Home Manager достаточно `home-manager switch --flake /home/artlaus/nixos-config#artlaus`.

Проверка:

```bash
systemctl is-active password-manager-tailscale-serve
systemctl --user is-active password-manager-webdav
systemctl --user is-active password-manager-backup.timer
tailscale serve status
```

Ожидаемый URL: `https://orpheus.tail5d0ceb.ts.net:8443/vault/Passwords.kdbx`.

`tailscale serve status` должен показывать `https://orpheus.tail5d0ceb.ts.net:8443`.
Если вместо этого видно `No serve config`, значит ещё активна старая конфигурация с
foreground-процессом; повторите `nixos-rebuild switch` — новый юнит использует `--bg`.

### 2. Создать учётные данные WebDAV (вручную, интерактивно)

```bash
passwords-setup-auth
```

Скрипт спросит имя пользователя и пароль WebDAV **дважды** через `getpass` (без эха),
создаст оба файла с режимом `0600` и не запишет пароль в историю команд, Nix или логи.
Если файлы уже есть, он откажется перезаписывать их без `--force`.

### 3. Создать базу в KeePassXC

Откройте KeePassXC через Rofi или `SUPER + ,` (запускается `keepassxc-vault`), затем:

1. Database → New Database.
2. Путь: `~/Documents/Orpheus/Private/Passwords/Passwords.kdbx`.
3. Формат **KDBX 4**.
4. Master password: придумайте сами. **Никуда не сохраняйте его.**
5. KDF: **Argon2id**. Внутренний шифр: AES-256 с HMAC-SHA256 (или Twofish/ChaCha20,
   если сознательно выбрано; KeePassDX и KeePassXC понимают все три).
6. **Без keyfile**: ключевой файл потребовалось бы тоже синхронизировать.
7. Сохраните базу и закройте её перед первой передачей.

### 4. Первая передача

На десктопе:

```bash
passwords-sync status
```

Если статус `только локальная база — можно push`:

```bash
passwords-sync push
```

Если база создаётся на телефоне, на десктопе наоборот:

```bash
passwords-sync pull
```

Если `конфликт` — **ничего не перезаписывайте**. Смотрите раздел «Конфликты».

### 5. Android

Установите из F-Droid:

- **KeePassDX libre** (`com.kunzisoft.keepass.libre`) — Autofill, биометрия,
  TOTP, генератор паролей. Работает с локальной копией базы без интернета.
- **Termux** (`com.termux`) — терминал с пакетами; версия из F-Droid требует
  Android 7+, то есть совместима с `m32`.

KeePassDX **не имеет собственного WebDAV-клиента**; вместо платного SAF-провайдера
используется локальная копия `Passwords.kdbx` и ручная передача через rclone в Termux.
Это не транзакционная синхронизация: обе стороны — обычные файлы, а разрешение
конфликтов выполняется вручную.

### Подготовка Termux

1. В Termux: `pkg update && pkg install rclone`.
2. Создайте конфиг (не показывайте пароль на экране и не сохраняйте его в истории):

   ```sh
   umask 077
   RCLONE_CONFIG="$HOME/.config/rclone/rclone.conf"
   install -d -m 700 "${RCLONE_CONFIG%/*}"
   printf '%s\n' \
     '[orpheus]' \
     'type = webdav' \
     'url = https://orpheus.tail5d0ceb.ts.net:8443/vault/' \
     'vendor = other' \
     'user = ВАШ_ЛОГИН_WEBDAV' \
     'pass = ЗАШИФРОВАННЫЙ_ПАРОЛЬ' > "$RCLONE_CONFIG"
   chmod 600 "$RCLONE_CONFIG"
   ```

   Зашифрованный пароль получите командой `rclone obscure 'ВАШ_ПАРОЛЬ_WEBDAV'`;
   логин и пароль — те же, что созданы через `passwords-setup-auth`. Пароль не должен
   попадать в Nix, Git, env или shell history. После ввода очистите историю Termux.

3. Проверьте доступ (телефон должен быть в tailnet):

   ```sh
   rclone ls orpheus:
   ```

### Рабочий цикл

Пусть локальная копия KeePassDX лежит в `$HOME/Documents/Passwords.kdbx` в Termux
(настроить путь можно в KeePassDX через SAF). Перед каждым изменением подтяните
актуальную версию, после изменения — отправьте её:

```sh
# забрать свежую базу с десктопа (перезаписывает локальную копию!)
rclone copyto orpheus:Passwords.kdbx "$HOME/Documents/Passwords.kdbx"

# отправить изменённую базу на десктоп
rclone copyto "$HOME/Documents/Passwords.kdbx" orpheus:Passwords.kdbx
```

`copyto` не объединяет KDBX: если обе стороны изменились, одна из них будет
перезаписана. Поэтому перед передачей убедитесь, что другая сторона не менялась,
а десктоп после загрузки обязан выполнить `passwords-sync status`. При расхождении
`passwords-sync` создаст копии в `~/.local/state/password-manager/conflicts/` —
удалять их нельзя до ручного разбора. Для безопасного цикла держите только одну «главную» копию: редактируйте
на телефоне **или** на десктопе, но не одновременно.

Для проверки целостности перед передачей можно использовать SHA-256 из `passwords-sync status`
на десктопе; на телефоне — `sha256sum "$HOME/Documents/Passwords.kdbx"` в Termux.
В KeePassDX включите Autofill, биометрию, TOTP и генератор паролей.

RSAF и WebDAV Provider не используются: RSAF требует Android 9+ и не ставится на
`m32`, а WebDAV Provider платный. Альтернативы из F-Droid с готовым SAF/WebDAV
безопасно не подходят: RCX VCP помечен как preview с ожидаемой потерей данных,
EasySync требует Android 10 и работает только с медиа/загрузками.

Физическое тестирование на устройстве `m32` мной **не проводилось** — конфигурация
Android описана как процедура, а не как факт выполненного теста.

### 6. Браузер и Secret Service

- Установите расширение **KeePassXC-Browser** в Firefox.
- Нативный messaging manifest уже ставится Home Manager.
- В KeePassXC: Settings → Browser Integration → включено; advanced →
  «Update native messaging manifest files at startup» **выключено** (`UpdateBinaryPath=false`).
- Secret Service включён по умолчанию. Конфликтующего gnome-keyring на системе нет.
  Если KeePassXC закрыт или база не открыта, `org.freedesktop.secrets` недоступен — это нормально.

### 7. Импорт логинов Firefox (выполнено 2026-11-30)

- Экспорт из `about:logins` → **Export Logins…** (242 записи).
- Подготовлен CSV с колонками `group,title,url,username,password`: человеческие
  названия (`Google — Accounts`, `Госуслуги — ЕСИА`, `СберБанк — ACS1`, `GitHub`)
  и отдельная группа `Импорт Firefox`.
- Хэшами SHA-256 подтверждено, что `url`, `username` и `password` побайтово
  совпадают с исходным экспортом.
- Импорт: Database → Import… → CSV, сопоставление `group → Group`, `title → Title`,
  `url → URL`, `username → User Name`, `password → Password`.
- Иконки: выделить группу, `Ctrl+A`, правой кнопкой → **Download Favicon**
  (работает только для записей с http(s)-URL).
- Временные CSV после импорта удалены через `shred -u`; пароли не попадали ни в
  репозиторий, ни в логи, ни в заметки. База после импорта синхронизирована и забэкаплена.

## Ежедневный рабочий процесс

```bash
passwords-sync status   # только чтение, ничего не меняет
passwords-sync pull     # получить удалённую версию
passwords-sync push     # отправить локальную версию
passwords-sync backup   # версионированный бэкап
```

Перед `push`/`pull` закройте базу в KeePassXC: это исключает чтение файла в момент
автосохранения. На телефоне не редактируйте базу одновременно с десктопом.

### Конфликты

Хэлпер хранит `baseline` (SHA-256 последней согласованной версии) в
`~/.local/state/password-manager/sync-state.json`. Правила:

- удалённая версия == baseline, локальная изменилась → `push` разрешён;
- локальная версия == baseline, удалённая изменилась → `pull` разрешён;
- изменились обе и различаются → операция **отклоняется**, создаются копии
  `~/.local/state/password-manager/conflicts/<timestamp>-{local,remote}.kdbx`;
- baseline нет, а базы различаются → операция отклоняется.

Кроме того, WsgiDAV **перед каждым PUT** копирует текущий файл в
`~/.local/state/password-manager/versions/` с временной меткой и SHA-256. Поэтому
даже при ошибке клиента или действиях телефона предыдущая версия не теряется.

Это **процедурная двусторонняя передача с защитой от тихой потери**, а не
транзакционная синхронизация. Автообъединения нет: конфликт решается вручную.

После ручного объединения в KeePassXC снова вызовите `status` и затем `push`
или `pull`.

## Бэкап и восстановление

- Каталог: `/mnt/Юркин-1ТА/Password-Backups`.
- Имя: `Passwords-<UTC>-<sha12>.kdbx`, режим `0600`, каталог `0700`.
- Retention: 90 последних копий; удаление старых логируется в `index.log`.
- Таймер пропускает бэкап, если `/mnt/Юркин-1ТА` не смонтирован.
- Проверка целостности: `passwords-sync verify-backup` (сверяет SHA из имени файла).

Процедура восстановления:

1. Убедиться, что внешний диск смонтирован.
2. Выбрать нужную копию в `/mnt/Юркин-1ТА/Password-Backups`.
3. Скопировать её в `~/Documents/Orpheus/Private/Passwords/Passwords.kdbx`
   с режимом `0600`.
4. Открыть базу мастер-паролем, проверить записи.
5. Сбросить baseline только после осознанного решения:
   `rm ~/.local/state/password-manager/sync-state.json`, затем `passwords-sync status`
   и `passwords-sync push` (если восстановленная версия должна стать главной).

**Фактический тест восстановления должен выполнить пользователь.** Я не создавал
боевую базу и не могу провести настоящий restore без мастер-пароля и устройства.

## Quickshell и безопасность UI

Quickshell не трогается: он по-прежнему владеет баром, уведомлениями и App Center.
Новый desktop-файл просто появляется в существующем лаунчере. Никаких паролей в
QML, скриптах, логах или IPC нет; второй базы нет; кастомной криптографии нет.

## Что проверено, а что нет

Проверено на временных тестовых данных (без боевой базы и мастер-пароля):

- `nix eval` и `nix build` для `newbox` и standalone Home Manager;
- WsgiDAV: `401` без авторизации, `200` GET, `204` PUT и архив версии перед PUT;
- `passwords-sync`: `status`, `push`, `pull`, отказ при конфликте и сохранение
  conflict-копий через HTTPS `tailscale serve` на временном порту;
- бэкап: создание копий, retention, `verify-backup`;
- каналы Android: RSAF требует Android 9+ и не ставится на `m32`, WebDAV Provider
  платный; используется KeePassDX + Termux/rclone с ручной передачей KDBX.

**Не проверено:** создание реальной KDBX, ввод мастер-пароля, физическое устройство
Android и фактическое восстановление из бэкапа. Это требует действий пользователя.

## Изменённые файлы

- `home/features/desktop/password-manager/` — новый модуль.
- `home/features/desktop/default.nix` — импорт модуля.
- `home/features/desktop/compositor/hyprland.nix` — одна привязка `SUPER+,`.
- `system/password-manager.nix` — новый системный модуль `tailscale serve`.
- `hosts/newbox/default.nix` — импорт и включение системного модуля.
