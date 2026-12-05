#!/usr/bin/env bash
# Меняет организацию, имя пакета, Summary и отображаемые названия приложения
# в локальных файлах проекта. Linux и macOS (bash 3.2+).
#
# Что меняется:
#   rpm/<пакет>.spec     - Name, Summary (файл переименовывается)
#   rpm/<пакет>.desktop  - Icon, Exec, Name, Name[ru], Comment, OrganizationName,
#                          ApplicationName (файл переименовывается)
#   ci/build_rpm.sh      - строка SPEC_FILE
#   README.md            - упоминания rpm/<пакет>.spec
#
# Перед записью создаётся резервная копия в .rename-backup/<дата>/.
# Ничего не запускается и не скачивается, затрагиваются только перечисленные файлы.
set -eu

usage() {
    cat <<'EOF'
Использование: bash scripts/rename-package.sh [параметры]

  --organization ВАЛ   организация, например ru.mycompany
  --app-name ИМЯ       имя приложения, например mygame
  --summary ТЕКСТ      Summary RPM-пакета (и Comment в .desktop)
  --name ТЕКСТ         отображаемое название по умолчанию
  --name-ru ТЕКСТ      отображаемое название для русского языка
  --dry-run            только показать, что будет изменено
  --yes                не спрашивать подтверждение
  -h, --help           эта справка

Не указанные параметры запрашиваются интерактивно (Enter оставляет текущее значение).
Имя пакета получается как <организация>.<имя приложения>.
EOF
}

NEW_ORGANIZATION=""
NEW_APP_NAME=""
NEW_SUMMARY=""
NEW_NAME=""
NEW_NAME_RU=""
DRY_RUN=no
ASSUME_YES=no

while [ "$#" -gt 0 ]; do
    case "$1" in
        --organization|--app-name|--summary|--name|--name-ru)
            if [ "$#" -lt 2 ]; then
                echo "ОШИБКА: у параметра $1 нет значения" >&2
                exit 2
            fi
            case "$1" in
                --organization) NEW_ORGANIZATION="$2" ;;
                --app-name) NEW_APP_NAME="$2" ;;
                --summary) NEW_SUMMARY="$2" ;;
                --name) NEW_NAME="$2" ;;
                --name-ru) NEW_NAME_RU="$2" ;;
            esac
            shift 2
            ;;
        --dry-run) DRY_RUN=yes; shift ;;
        --yes) ASSUME_YES=yes; shift ;;
        -h|--help) usage; exit 0 ;;
        *)
            echo "ОШИБКА: неизвестный параметр: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

fail() {
    echo "ОШИБКА: $1" >&2
    exit 1
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

TEMP_DIR="$(mktemp -d)"
BACKUP_DIR=""

on_exit() {
    exit_status=$?
    rm -rf "${TEMP_DIR}"
    if [ "${exit_status}" -ne 0 ] && [ -n "${BACKUP_DIR}" ]; then
        echo "Скрипт завершился с ошибкой. Исходные файлы сохранены в ${BACKUP_DIR}" >&2
    fi
}
trap on_exit EXIT

trim() {
    printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# Печатает значение первой строки файла, начинающейся с префикса (без пробелов по краям).
read_value() {
    file_path="$1"
    prefix="$2"
    escaped_prefix="$(printf '%s' "${prefix}" | sed 's/[][\.*^$/]/\\&/g')"
    matched_line="$(grep -m1 "^${escaped_prefix}" "${file_path}" | tr -d '\r' || true)"
    trim "${matched_line#"${prefix}"}"
}

ORGANIZATION_PATTERN='^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'
APP_NAME_PATTERN='^[A-Za-z][A-Za-z0-9_]*$'

validate_organization() {
    if ! [[ "$1" =~ $ORGANIZATION_PATTERN ]]; then
        fail "организация '$1' некорректна: нужен вид ru.mycompany (минимум два сегмента из латиницы, цифр и _, сегмент начинается с буквы)"
    fi
}

validate_app_name() {
    if ! [[ "$1" =~ $APP_NAME_PATTERN ]]; then
        fail "имя приложения '$1' некорректно: латиница, цифры и _, начинается с буквы"
    fi
}

validate_text() {
    label="$1"
    value="$2"
    allow_empty="$3"
    if [ -z "${value}" ]; then
        if [ "${allow_empty}" = yes ]; then
            return 0
        fi
        fail "значение '${label}' не может быть пустым"
    fi
    case "${value}" in
        *%*) fail "в '${label}' нельзя использовать символ % (в spec он означает макрос)" ;;
    esac
    if printf '%s' "${value}" | LC_ALL=C grep -q '[[:cntrl:]]'; then
        fail "в '${label}' есть управляющие символы"
    fi
}

ask() {
    prompt_text="$1"
    default_value="$2"
    if [ -t 0 ]; then
        read -r -p "${prompt_text} [${default_value}]: " answer
        answer="$(trim "${answer}")"
        printf '%s' "${answer:-${default_value}}"
    else
        printf '%s' "${default_value}"
    fi
}

# Определение текущего состояния
spec_candidates=(rpm/*.spec)
if [ "${#spec_candidates[@]}" -ne 1 ] || [ ! -f "${spec_candidates[0]}" ]; then
    fail "в rpm/ должен быть ровно один .spec-файл"
fi
OLD_SPEC="${spec_candidates[0]}"
OLD_PACKAGE="$(read_value "${OLD_SPEC}" "Name:")"
[ -n "${OLD_PACKAGE}" ] || fail "не найдена строка Name: в ${OLD_SPEC}"
if ! [[ "${OLD_PACKAGE}" =~ $ORGANIZATION_PATTERN ]]; then
    fail "текущее имя пакета '${OLD_PACKAGE}' в ${OLD_SPEC} не похоже на организация.приложение"
fi

OLD_DESKTOP="rpm/${OLD_PACKAGE}.desktop"
[ -f "${OLD_DESKTOP}" ] || fail "не найден ${OLD_DESKTOP} (имя .desktop должно совпадать с Name в spec)"

OLD_ORGANIZATION="$(read_value "${OLD_DESKTOP}" "OrganizationName=")"
OLD_APP_NAME="$(read_value "${OLD_DESKTOP}" "ApplicationName=")"
OLD_SUMMARY="$(read_value "${OLD_SPEC}" "Summary:")"
OLD_NAME="$(read_value "${OLD_DESKTOP}" "Name=")"
OLD_NAME_RU="$(read_value "${OLD_DESKTOP}" "Name[ru]=")"

if [ "${OLD_ORGANIZATION}.${OLD_APP_NAME}" != "${OLD_PACKAGE}" ]; then
    fail "в ${OLD_DESKTOP} OrganizationName.ApplicationName (${OLD_ORGANIZATION}.${OLD_APP_NAME}) не совпадает с Name в spec (${OLD_PACKAGE}). Исправьте вручную и запустите скрипт снова."
fi

# Новые значения
[ -n "${NEW_ORGANIZATION}" ] || NEW_ORGANIZATION="$(ask "Организация" "${OLD_ORGANIZATION}")"
[ -n "${NEW_APP_NAME}" ] || NEW_APP_NAME="$(ask "Имя приложения" "${OLD_APP_NAME}")"
[ -n "${NEW_SUMMARY}" ] || NEW_SUMMARY="$(ask "Summary RPM-пакета" "${OLD_SUMMARY}")"
[ -n "${NEW_NAME}" ] || NEW_NAME="$(ask "Отображаемое название (по умолчанию)" "${OLD_NAME}")"
[ -n "${NEW_NAME_RU}" ] || NEW_NAME_RU="$(ask "Отображаемое название (русский)" "${OLD_NAME_RU:-${NEW_NAME}}")"

NEW_ORGANIZATION="$(trim "${NEW_ORGANIZATION}")"
NEW_APP_NAME="$(trim "${NEW_APP_NAME}")"
NEW_SUMMARY="$(trim "${NEW_SUMMARY}")"
NEW_NAME="$(trim "${NEW_NAME}")"
NEW_NAME_RU="$(trim "${NEW_NAME_RU}")"

validate_organization "${NEW_ORGANIZATION}"
validate_app_name "${NEW_APP_NAME}"
validate_text "Summary" "${NEW_SUMMARY}" no
validate_text "Название по умолчанию" "${NEW_NAME}" no
validate_text "Название (русский)" "${NEW_NAME_RU}" yes

NEW_PACKAGE="${NEW_ORGANIZATION}.${NEW_APP_NAME}"
NEW_SPEC="rpm/${NEW_PACKAGE}.spec"
NEW_DESKTOP="rpm/${NEW_PACKAGE}.desktop"

if [ "${NEW_SPEC}" != "${OLD_SPEC}" ] && [ -e "${NEW_SPEC}" ]; then
    fail "${NEW_SPEC} уже существует"
fi
if [ "${NEW_DESKTOP}" != "${OLD_DESKTOP}" ] && [ -e "${NEW_DESKTOP}" ]; then
    fail "${NEW_DESKTOP} уже существует"
fi

# Преобразование содержимого (результат пишется во временные файлы)
split_carriage_return() {
    carriage=""
    case "$line" in
        *$'\r')
            carriage=$'\r'
            line="${line%$'\r'}"
            ;;
    esac
}

transform_spec() {
    input_file="$1"
    output_file="$2"
    in_preamble=yes
    name_done=no
    summary_done=no
    : > "${output_file}"
    while IFS= read -r line || [ -n "${line}" ]; do
        split_carriage_return
        case "${line}" in
            %description*) in_preamble=no ;;
        esac
        if [ "${in_preamble}" = yes ]; then
            case "${line}" in
                Name:*)
                    if [ "${name_done}" = no ]; then
                        line="Name: ${NEW_PACKAGE}"
                        name_done=yes
                    fi
                    ;;
                Summary:*)
                    if [ "${summary_done}" = no ]; then
                        line="Summary: ${NEW_SUMMARY}"
                        summary_done=yes
                    fi
                    ;;
            esac
        fi
        printf '%s%s\n' "${line}" "${carriage}" >> "${output_file}"
    done < "${input_file}"
}

transform_desktop() {
    input_file="$1"
    output_file="$2"
    section=""
    russian_name_present=no
    if grep -q '^Name\[ru\]=' "${input_file}"; then
        russian_name_present=yes
    fi
    : > "${output_file}"
    while IFS= read -r line || [ -n "${line}" ]; do
        split_carriage_return
        append_russian_name=no
        case "${line}" in
            "["*"]") section="${line}" ;;
        esac
        case "${section}" in
            "[Desktop Entry]")
                case "${line}" in
                    Icon=*) line="Icon=${NEW_PACKAGE}" ;;
                    Exec=*) line="${line//${OLD_PACKAGE}/${NEW_PACKAGE}}" ;;
                    Name=*)
                        line="Name=${NEW_NAME}"
                        if [ "${russian_name_present}" = no ] && [ -n "${NEW_NAME_RU}" ]; then
                            append_russian_name=yes
                        fi
                        ;;
                    "Name[ru]="*)
                        if [ -n "${NEW_NAME_RU}" ]; then
                            line="Name[ru]=${NEW_NAME_RU}"
                        fi
                        ;;
                    Comment=*)
                        current_comment="$(trim "${line#Comment=}")"
                        if [ "${current_comment}" = "${OLD_SUMMARY}" ]; then
                            line="Comment=${NEW_SUMMARY}"
                        fi
                        ;;
                esac
                ;;
            "[X-Application]")
                case "${line}" in
                    OrganizationName=*) line="OrganizationName=${NEW_ORGANIZATION}" ;;
                    ApplicationName=*) line="ApplicationName=${NEW_APP_NAME}" ;;
                esac
                ;;
        esac
        printf '%s%s\n' "${line}" "${carriage}" >> "${output_file}"
        if [ "${append_russian_name}" = yes ]; then
            printf 'Name[ru]=%s%s\n' "${NEW_NAME_RU}" "${carriage}" >> "${output_file}"
        fi
    done < "${input_file}"
}

transform_build_script() {
    input_file="$1"
    output_file="$2"
    : > "${output_file}"
    while IFS= read -r line || [ -n "${line}" ]; do
        split_carriage_return
        case "${line}" in
            'SPEC_FILE="rpm/'*) line="SPEC_FILE=\"${NEW_SPEC}\"" ;;
        esac
        printf '%s%s\n' "${line}" "${carriage}" >> "${output_file}"
    done < "${input_file}"
}

transform_readme() {
    input_file="$1"
    output_file="$2"
    old_reference="rpm/${OLD_PACKAGE}.spec"
    : > "${output_file}"
    while IFS= read -r line || [ -n "${line}" ]; do
        split_carriage_return
        line="${line//${old_reference}/${NEW_SPEC}}"
        printf '%s%s\n' "${line}" "${carriage}" >> "${output_file}"
    done < "${input_file}"
}

NEW_SPEC_CONTENT="${TEMP_DIR}/spec"
NEW_DESKTOP_CONTENT="${TEMP_DIR}/desktop"
NEW_BUILD_SCRIPT_CONTENT="${TEMP_DIR}/build_rpm.sh"
NEW_README_CONTENT="${TEMP_DIR}/readme"

transform_spec "${OLD_SPEC}" "${NEW_SPEC_CONTENT}"
transform_desktop "${OLD_DESKTOP}" "${NEW_DESKTOP_CONTENT}"

BUILD_SCRIPT="ci/build_rpm.sh"
README_FILE="README.md"
HAS_BUILD_SCRIPT=no
HAS_README=no
if [ -f "${BUILD_SCRIPT}" ]; then
    HAS_BUILD_SCRIPT=yes
    transform_build_script "${BUILD_SCRIPT}" "${NEW_BUILD_SCRIPT_CONTENT}"
fi
if [ -f "${README_FILE}" ]; then
    HAS_README=yes
    transform_readme "${README_FILE}" "${NEW_README_CONTENT}"
fi

# Проверка результата до записи в проект
check_equal() {
    label="$1"
    actual="$2"
    expected="$3"
    if [ "${actual}" != "${expected}" ]; then
        fail "самопроверка не пройдена для ${label}: получено '${actual}', ожидалось '${expected}'"
    fi
}

check_equal "Name в spec" "$(read_value "${NEW_SPEC_CONTENT}" "Name:")" "${NEW_PACKAGE}"
check_equal "Summary в spec" "$(read_value "${NEW_SPEC_CONTENT}" "Summary:")" "${NEW_SUMMARY}"
check_equal "Icon" "$(read_value "${NEW_DESKTOP_CONTENT}" "Icon=")" "${NEW_PACKAGE}"
check_equal "Name" "$(read_value "${NEW_DESKTOP_CONTENT}" "Name=")" "${NEW_NAME}"
check_equal "OrganizationName" "$(read_value "${NEW_DESKTOP_CONTENT}" "OrganizationName=")" "${NEW_ORGANIZATION}"
check_equal "ApplicationName" "$(read_value "${NEW_DESKTOP_CONTENT}" "ApplicationName=")" "${NEW_APP_NAME}"
if [ -n "${NEW_NAME_RU}" ]; then
    check_equal "Name[ru]" "$(read_value "${NEW_DESKTOP_CONTENT}" "Name[ru]=")" "${NEW_NAME_RU}"
fi
if ! grep -q -F -- "/usr/bin/${NEW_PACKAGE} --main-pack /usr/share/${NEW_PACKAGE}/resources.pck" "${NEW_DESKTOP_CONTENT}"; then
    echo "ПРЕДУПРЕЖДЕНИЕ: строка Exec= в .desktop не содержит стандартный путь /usr/bin/${NEW_PACKAGE}; проверьте её вручную." >&2
fi

echo
echo "План изменений:"
echo "  Пакет:              ${OLD_PACKAGE} -> ${NEW_PACKAGE}"
echo "  Организация:        ${OLD_ORGANIZATION} -> ${NEW_ORGANIZATION}"
echo "  Имя приложения:     ${OLD_APP_NAME} -> ${NEW_APP_NAME}"
echo "  Summary:            ${OLD_SUMMARY} -> ${NEW_SUMMARY}"
echo "  Название:           ${OLD_NAME} -> ${NEW_NAME}"
echo "  Название (ru):      ${OLD_NAME_RU:-<нет>} -> ${NEW_NAME_RU:-<без изменений>}"
echo "  Файлы:              ${OLD_SPEC} -> ${NEW_SPEC}"
echo "                      ${OLD_DESKTOP} -> ${NEW_DESKTOP}"
[ "${HAS_BUILD_SCRIPT}" = yes ] && echo "                      ${BUILD_SCRIPT} (SPEC_FILE)"
[ "${HAS_README}" = yes ] && echo "                      ${README_FILE} (ссылки на spec)"
echo

if [ "${DRY_RUN}" = yes ]; then
    echo "Режим --dry-run: файлы не изменены."
    exit 0
fi

if [ "${ASSUME_YES}" != yes ]; then
    if [ ! -t 0 ]; then
        fail "нет интерактивного ввода: добавьте --yes для применения без подтверждения"
    fi
    read -r -p "Применить изменения? [y/N]: " confirmation
    case "${confirmation}" in
        y|Y|yes|YES|д|Д|да|Да) ;;
        *)
            echo "Отменено, файлы не изменены."
            exit 0
            ;;
    esac
fi

# Резервная копия и запись
BACKUP_DIR=".rename-backup/$(date +%Y%m%d-%H%M%S)"
mkdir -p "${BACKUP_DIR}/rpm" "${BACKUP_DIR}/ci"
cp -p "${OLD_SPEC}" "${OLD_DESKTOP}" "${BACKUP_DIR}/rpm/"
[ "${HAS_BUILD_SCRIPT}" = yes ] && cp -p "${BUILD_SCRIPT}" "${BACKUP_DIR}/ci/"
[ "${HAS_README}" = yes ] && cp -p "${README_FILE}" "${BACKUP_DIR}/"

if [ "${NEW_SPEC}" != "${OLD_SPEC}" ]; then
    mv "${OLD_SPEC}" "${NEW_SPEC}"
fi
cat "${NEW_SPEC_CONTENT}" > "${NEW_SPEC}"

if [ "${NEW_DESKTOP}" != "${OLD_DESKTOP}" ]; then
    mv "${OLD_DESKTOP}" "${NEW_DESKTOP}"
fi
cat "${NEW_DESKTOP_CONTENT}" > "${NEW_DESKTOP}"

if [ "${HAS_BUILD_SCRIPT}" = yes ]; then
    cat "${NEW_BUILD_SCRIPT_CONTENT}" > "${BUILD_SCRIPT}"
fi
if [ "${HAS_README}" = yes ]; then
    cat "${NEW_README_CONTENT}" > "${README_FILE}"
fi

echo "Готово. Резервная копия: ${BACKUP_DIR}"
echo "Проверьте результат командой: git status && git diff"
echo "Не затронуты: project.godot (config/name), иконки, LICENSE/AUTHORS."
BACKUP_DIR=""
