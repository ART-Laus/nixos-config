# Notes: мультимедиа и нумерованные списки — TDD отчёт

## Источник требований

Требования из технического задания на интеграцию мультимедиа в `Notes` и исправление отображения нумерованных списков в `render.nix`.

## Пользовательские сценарии

1. **Изображения в заметке (Alacritty)**: пользователь ставит курсор на вложение (`![[...]]`, `![](...)`, `[[title][path]]`, `<img src="...">`), открывает предпросмотр (`gf` или `<leader>nw<CR>`), видит растровое представление под строкой вложения с сохранением пропорций, может скрыть/показать (`<leader>nwx` / `<leader>nww`), прокручивать документ и изменять ширину окна без создания новых буферов/окон и без изменения текста.
2. **Аудио и голосовые сообщения**: пользователь запускает `.ogg/.opus/.mp3/.m4a/.wav` через постоянный процесс `mpv` по JSON IPC, управляет паузой/перемоткой/громкостью/переключением между голосовыми, продолжает редактировать и переключаться между буферами во время воспроизведения.
3. **Видео и кружочки Telegram**: пользователь запускает `.mp4`, слышит звук и видит покадровую отрисовку через `--vo=tct` в тех же часах `mpv`, может ставить на паузу, скрывать/возвращать видеообласть и дожидаться чистого завершения по EOF.
4. **Нумерованные списки**: при нажатии `Enter` и отрисовке `render.nix` литералы `1.`, `2.`, `10.` остаются видимыми как в Insert, так и в Normal режиме.

## Отчёт по задачам (RED -> GREEN)

- **Парсинг, пути, HTML-теги, Telegram-регистр (`Meta/attachments` -> `Meta/Attachments`) и конфликты клавиш**:
  - RED: коммит `e5005ad` — `bash tests/run.sh` (`media spec FAILED`: 14 несовпадений, включая HTML-теги, экранирование `%20`/`%23`, `Meta/attachments`, неоднозначные basename).
  - GREEN: коммит `b701725` — `bash tests/run.sh` (`notes media spec: 70 checks OK`, `notes media_player spec: 43 checks OK`, `notes media workflow OK`).
- **Воспроизведение и inline-отрисовка, сохранение видимых имён вложений, навигация и скроллинг**:
  - RED: коммит `7dde65e` — `tests/media_workflow.lua` с собранным store runtime упал на строке 56 (`rendered filename`), т.к. `render.nix` обрезал URL-encoded/сбалансированные имена и ссылки, а `links.nix` / `actions.nix` открывали медиа как обычные буферы/ссылки.
  - GREEN: исправления в `render.nix`, `media.nix`, `links.nix`, `actions.nix` — `bash tests/run.sh` (`7/7` наборов зелёные) и прогон `tests/media_workflow.lua` на пересобранном store generation (`/nix/store/5jw401babgrfy3b2npw56sshy4zc9crc-home-manager-generation`).

## Таблица гарантий

| # | Что гарантировано | Тест / команда | Тип | Результат |
|---|-------------------|----------------|-----|-----------|
| 1 | Распознавание MD/Wiki/[[Title][addr]]/HTML-вложений, исключение code/fenced блоков, 70 проверок | `notes/tests/media_spec.lua` | unit | PASS |
| 2 | Постоянный процесс `mpv` по JSON IPC, `toggle`, `seek`, `volume`, EOF, реконнект, `VimLeavePre` cleanup (43 проверки) | `notes/tests/media_player_spec.lua` | integration | PASS |
| 3 | Сквозной сценарий PNG/GIF/JPG/WEBP/OGG/OPUS/MP4, скроллинг, resize, смена буфера, `gf`/`nl`/split/tab без новых буферов/окон, неизменный Markdown | `notes/tests/media_workflow.lua` (source + Nix store rtp) | e2e | PASS |
| 4 | Отрисовка и автопродолжение нумерованных списков в pty с собранной генерацией | PTY-проверка `1. Первый элемент` -> `2. Vtoroy` -> `3. Tretiy` | e2e | PASS |
| 5 | Базовые регрессии Notes (`spec`, `spec2`, `workflow`, `render_spec`) | `bash tests/run.sh` | unit/e2e | PASS |

## Ограничения и непокрытые аспекты

- В тестовом контуре звук проверялся с `audio_output = 'null'` (при этом сам `mpv` отдельно проверен на системном выводе PipeWire: `AO: [pipewire] 48000Hz mono 1ch floatp`).
- Графика в Alacritty ограничена полублоками Unicode (`▄` + квантованные truecolor highlight-группы в `virt_lines`), т.к. Alacritty 0.17 не поддерживает Kitty Graphics Protocol / Sixel.
- Полноценный системный rebuild (`rbs` / `sudo nixos-rebuild switch --flake .#newbox`) ещё не выполнялся пользователем — новый store generation собран локально через `nix build` и проверен напрямую.
