# Godot -> RPM для ОС Аврора через GitVerse CI/CD

Минимальный Godot 4.4 проект (кнопка-счётчик и вращающаяся иконка) и пайплайн GitVerse, который на каждый `git push` собирает подписанные RPM-пакеты для `aarch64` и `armv7hl` на встроенном облачном раннере.

## Как это работает

1. Job идёт на облачном раннере GitVerse (`ubuntu-latest`). Раннер не даёт доступ к `docker.sock`, поэтому сборочный шаг запускается как Docker-шаг `uses: docker://hub.omp.ru/public/sdk-build-tools:5.1.3` (там есть `apptool` - кросс-сборщик Авроры). Тега `latest` в реестре нет, нужные версии смотрите на [портале Авроры](https://developer.auroraos.ru/downloads). Клонирование и загрузка артефакта идут на обычном раннере.
2. `ci/build_rpm.sh` скачивает [форк Godot 4.4.1 для ОС Аврора](https://github.com/savegame/godot/releases/tag/4.4.1-auroraos-4) (редактор и шаблоны экспорта) и статический `patchelf`.
3. Редактор в режиме `--headless` импортирует ресурсы и экспортирует `build/game.pck` (пресет `Linux` из `export_presets.cfg`, текстуры ETC2/ASTC). Ошибки `progress_dialog` при импорте - безвредный шум.
4. `apptool build` по `rpm/ru.pmifi.godotdemo.spec` упаковывает шаблон экспорта (как бинарник), PCK, `.desktop`, иконки и библиотеки `libfreetype`/`libxkbcommon` из sysroot Авроры в RPM. Валидатор Авроры запускается в составе сборки.
5. RPM подписывается публичным тестовым сертификатом разработчика из `certs/` (только для тестов) и сохраняется как артефакт `aurora-rpm`.

## Структура репозитория

| Путь | Назначение |
|:--|:--|
| `project.godot`, `main.tscn`, `main.gd`, `icon.svg` | Godot-проект |
| `export_presets.cfg` | Пресет экспорта PCK |
| `rpm/` | `.spec` и `.desktop` для RPM |
| `icons/` | Иконки приложения 86, 108, 128, 172 px |
| `certs/` | Тестовые ключ и сертификат разработчика |
| `ci/build_rpm.sh` | Сборка PCK и RPM |
| `.gitverse/workflows/build-rpm.yml` | Workflow GitVerse |

## Как запустить

1. Создайте репозиторий в GitVerse и запушьте туда содержимое этой папки.
2. В настройках репозитория (Настройки -> Репозиторий) включите тумблер **CI/CD** и нажмите «Обновить».
3. Workflow `build-rpm.yml` стартует на каждый push. Также его можно запустить вручную (`workflow_dispatch`).
4. После успешного запуска откройте его страницу и скачайте артефакт `aurora-rpm` (внутри два `.rpm`).

Версия пакета берётся из тега: тег `1.2.0` или `v1.2.0` даст пакет версии `1.2.0`, для остальных веток - `0.1.0`.

```bash
git tag 1.0.0
git push origin 1.0.0
```

## Установка на устройство/эмулятор

Подпись сертификатом разработчика подходит для устройств и эмулятора в режиме разработчика. Для современных устройств берите `*-aarch64.rpm`, для старых `armv7hl`. Для публикации в магазин используйте свой сертификат.

## Как адаптировать под свой проект

- Замените файлы Godot-проекта (`project.godot`, сцены, скрипты). Рендерер должен быть **Compatibility** - шаблоны Авроры поддерживают только его.
- Смените организацию, имя пакета, Summary и отображаемые названия (по умолчанию и русское) скриптом, он сам обновит `rpm/*.spec`, `rpm/*.desktop` (с переименованием файлов), `SPEC_FILE` в `ci/build_rpm.sh` и ссылки в этом README. Имя пакета имеет вид `организация.приложение`:

  ```bash
  # Linux / macOS
  bash scripts/rename-package.sh
  ```

  ```powershell
  # Windows
  powershell -ExecutionPolicy Bypass -File scripts\rename-package.ps1
  ```

  Без параметров скрипт спрашивает значения (Enter оставляет текущее). Можно передать их аргументами (`--organization`, `--app-name`, `--summary`, `--name`, `--name-ru`, `--dry-run`, `--yes` для bash и `-Organization`, `-AppName`, `-Summary`, `-DisplayName`, `-DisplayNameRu`, `-DryRun`, `-Yes` для PowerShell). Перед записью создаётся копия в `.rename-backup/`. Название проекта в `project.godot` (`config/name`) скрипт не трогает.
- Замените иконки в `icons/`.

## Локальная сборка (без CI)

```bash
docker run --rm -v "$PWD":/project -w /project hub.omp.ru/public/sdk-build-tools:5.1.3 sh ci/build_rpm.sh 0.1.0
ls out
```

## Источники

- [aurora_ci - шаблоны CI для Авроры на GitVerse](https://gitverse.ru/aurora_devs/aurora_ci)
- [auroraos-godot-rpm-template](https://github.com/savegame/auroraos-godot-rpm-template)
- [Экспорт Godot на ОС Аврора (ПМиФИ ОмГТУ)](https://wiki.pmifi.ru/ru/guides/godot-aurora)
- [Требования к .spec-файлу](https://developer.auroraos.ru/doc/software_development/guidelines/rpm_requirements/spec_requirements)
- [Синтаксис workflow GitVerse](https://gitverse.ru/docs/cicd/docs/workflow/)
