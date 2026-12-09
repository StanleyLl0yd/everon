<p align="center">
  <img src="assets/Everon.png" width="128" height="128" alt="Everon">
</p>

<h1 align="center">Everon</h1>

<p align="center"><strong>Пусть компьютер не спит, когда он нужен.</strong></p>

<p align="center">
  <a href="https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml"><img alt="Build" src="https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/StanleyLl0yd/everon?label=release&amp;sort=semver"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="Windows x64 and ARM64" src="https://img.shields.io/badge/Windows-x64%20%2F%20ARM64-0078D4?logo=windows11&amp;logoColor=white"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="macOS Universal 2" src="https://img.shields.io/badge/macOS-Universal%202-555555?logo=apple&amp;logoColor=white"></a>
  <a href="LICENSE"><img alt="PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-blue"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.ru.md">Русский</a> · <a href="https://stanleyll0yd.github.io/ru/apps/everon/">Сайт приложения</a>
</p>

Знакомая история: оставили компьютер скачивать большой файл, запустили долгий расчёт или показываете презентацию, а он вдруг решил, что пора спать? Everon поможет ему бодрствовать ровно столько, сколько вам нужно.

Это небольшая нативная утилита для Windows и macOS. Живёт в трее или строке меню, не занимает рабочий стол и не требует регистрации. Включили — и занимайтесь своими делами.

## Скачать Everon

**Версия 3.2.0** — выберите сборку для своего компьютера.

| Платформа | Скачать |
| --- | --- |
| Windows x64 | [Everon.exe](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon.exe) |
| Windows ARM64 | [Everon-arm64.exe](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-arm64.exe) |
| macOS 13 и новее (Apple silicon и Intel) | [Everon-macOS-universal.zip](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-macOS-universal.zip) |

[Все релизы, история изменений и контрольные суммы SHA-256](https://github.com/StanleyLl0yd/everon/releases/latest)

**Windows:** скачайте подходящий EXE и запустите. Установщик и права администратора не нужны.

**macOS:** распакуйте архив и откройте приложение. Для автозапуска удобнее перенести Everon в «Программы». Сборка подписана ad-hoc, без нотариализации; macOS может потребовать разрешить запуск штатными средствами системы.

## Что умеет

- **Бодрствовать по расписанию.** Сколько угодно, заданное время или до определённого часа. Быстрые таймеры на 15, 30, 60 и 120 минут всегда под рукой.
- **Не тратить заряд зря.** Можно отдельно удерживать экран включённым и учитывать работу от батареи и режим энергосбережения.
- **Слушаться одной горячей клавиши.** Настройте удобное сочетание или переключайте состояние через значок приложения.
- **Помнить ваши предпочтения.** Автозапуск по желанию, сохранение настроек, оставшееся время таймера и шесть языков интерфейса: русский, английский, немецкий, французский, итальянский и испанский.
- **Помогать в особых случаях.** Периодическая отправка клавиш доступна при необходимости, но по умолчанию выключена. В macOS для неё нужно отдельное системное разрешение.

## Как пользоваться

В Windows щёлкните по значку солнца в трее, чтобы открыть настройки, или правой кнопкой — для быстрых действий. На Mac всё управление находится в строке меню. Выберите таймер, настройте поведение экрана и включите Everon. Когда утилита больше не нужна, её можно отключить в любой момент.

Перенесли EXE в другую папку? Если пользуетесь автозапуском, включите его заново, чтобы обновить путь.

## Ничего лишнего

Everon использует штатные средства управления питанием системы. Без облака, обязательной учётной записи и тяжёлого фреймворка. Настройки остаются на вашем компьютере.

Утилита предотвращает автоматический сон, но не мешает вам вручную заблокировать, усыпить или выключить компьютер. Системные и корпоративные политики остаются в силе. Всё-таки последнее слово должно быть за вами.

## Для любознательных

В Windows — нативный Zig/Win32, на Mac — Objective-C/AppKit. Компактные сборки, локальные настройки и бережное отношение к ресурсам.

Windows ARM64 и универсальная сборка macOS проверяются в CI. Для регистрации значка в трее ARM64 и интерактивного меню есть задокументированное ограничение тестовой среды. Проверка на реальных устройствах и запуск на Intel — отдельные задачи. Подробности, сборка из исходников и проверка контрольных сумм — в [технической документации](docs/BUILD.md).

[История изменений](CHANGELOG.ru.md) · [Сообщить о проблеме](https://github.com/StanleyLl0yd/everon/issues) · [Сборка из исходников](docs/BUILD.md)

## Лицензия

Для некоммерческого использования по условиям [PolyForm Noncommercial License 1.0.0](LICENSE).

Автор — **Stanley Lloyd**.
