# Camera test Place

Roblox R6 tactical PvE prototype. Исходники и соответствие объектов Studio описаны в [CORE_REVIEW.md](CORE_REVIEW.md).

## Важно перед установкой

Обновлять серверный обработчик, Config, оружейные клиенты, ShootServer и SceneManager **одним комплектом**. Старый оружейный протокол несовместим с новым сервером.

- `src/shared` → `ReplicatedStorage.Modules.Shared`
- `src/client` → `ReplicatedStorage.Modules.Client`
- `src/server` → `ServerScriptService`
- `src/clientScripts` → `StarterPlayer.StarterPlayerScripts` (включая новый MasterVolumeController)
- `src/characterScripts` → `StarterPlayer.StarterCharacterScripts`
- Корневые `HandgunScript.client.luau` / `ShootServer.server.luau` → соответствующие скрипты внутри `ServerStorage.Weapons.PistolA1`
- Корневой `FistsClient.client.luau` → LocalScript внутри `StarterPack.Fists`

Не помещать Tool-скрипты в StarterPlayerScripts. Не запускать одновременно старую и новую копии HandgunScript/PistolClient. Перезапустить Play, чтобы обновились выданные экземпляры Tool.

В этом checkout нет моделей, animation assets, `.rbxl/.rbxlx` или `default.project.json`. Синхронизация Rojo не настроена этим репозиторием. Пять AI-файлов — заглушки, а не готовые поведения.

## Проверки

`core-regression.mjs` компилирует синтаксис всех Luau-файлов и запускает восемь наборов тестов с имитацией API. Инструкции запуска, изменения поведения, ограничения и Studio smoke-test — в [CORE_REVIEW.md](CORE_REVIEW.md).

Синтаксическая компиляция и моки не заменяют проверку типов, физики, репликации и анимаций в Roblox Studio.
