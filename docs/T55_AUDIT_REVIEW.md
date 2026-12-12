# T-55 — аудит сетевого звука и FX

Дата: 2026-12-13
Ветка: `fix/t55-network-audio-audit`
Статус: правки кода и документации внесены; запуск Godot и двухпроцессная ручная проверка не выполнялись в этой среде.

## Реализованные исправления

- **DreadDirector:** клиентские экземпляры могут воспроизводить локальный phantom ambience, но real-trigger (lure AI/spawn) выполняется только authority. После host spawn враг сразу публикуется через `WorldManager._publish_enemy_spawn()`.
- **Enemy voice на puppet-клиентах:** network state вызывает alert на переходе в INVESTIGATE и INVESTIGATE→CHASE, windup на edge attack-winding, pain при hit feedback, death до очистки snapshot buffer.
- **Динамит:** positional fuse звук запускается deferred из `DynamiteEntity` после установки spawn transform; thrower-only дублирующий звук удалён. Host explosion по-прежнему владеет gameplay и terrain; клиентский explosion relay воспроизводит также `dynamite_boom`. Host отправляет blast damage удалённому владельцу avatar через существующий `player_hit` RPC.
- **Sound cooldown:** локальный 3D cooldown scoped по sound ID + source position; host request throttle scoped per peer + sound ID, поэтому одновременно звучащие pickaxe swing/hit и шаги разных игроков не блокируют друг друга.
- **Noise throttle:** host request throttle scoped per peer + noise type; разные noise events не подавляют друг друга. Клиентский effective multiplier clamp до 0..2 до отправки, multiplier не применяется повторно.
- **Landing sounds:** host ретранслирует drop sound для всех сетевых prop типов, включая dynamite/flare; `flare_land` добавлен в whitelist.
- **Remote mix/pose:** network pose и one-shot footsteps несут sneaking flag (protocol 26); удалённая анимация crouch и шаги используют тот же sneak mix. Уровни: regular step -20 dB, sneak step -12 dB, pickaxe -4 dB, laser/прочие one-shot -11 dB. Remote drill/flamer loop громче и переключает CaveSFX/OccludedSFX по LOS к локальному listener.
- **Listener/transition:** SoundManager остаётся локальным; remote avatar не назначается AudioListener. Пул позиционных звуков очищается на переходах локации.
- **AI noise:** rock hit noise больше не зависит от наличия SoundManager, поэтому работает и в headless/offline.
- **Документация и regression check:** обновлён сетевой архитектурный документ и добавлена проверка, что один sound ID от разных источников проходит cooldown независимо.

## Проверка

Статически проверены исходные функции/контракты и внесены изменения в branch. Godot CLI недоступен через GitHub connector, поэтому синтаксическая сборка и headless suite не запускались. Не выдавать manual/runtime критерии за пройденные.

### Ручной host/client checklist

1. HOST и CLIENT по очереди ходят/крадутся: второй слышит правильный уровень шагов; инициатор не слышит дубликат.
2. Бур и огнемёт: звук позиционный, следует за avatar, стена переключает в occluded mix, stop/death выключает loop.
3. Кирка: swing + hit в одном коротком интервале доходят обоим; удар по врагу/породе/твёрдой породе слышен с правильной позиции и без дубликатов.
4. Laser, drop, flare landing и dynamite fuse/boom слышны всем с корректной 3D позицией.
5. Dynamite blast наносит урон host player и remote player owner в радиусе; HP/integrity меняется ровно один раз.
6. Client DreadDirector не создаёт врага; host real spawn появляется у клиента с тем же network ID.
7. Remote enemy voice cues слышны при alert, attack windup, damage и death; occlusion соответствует LOS.
8. Переход mine/base/surface останавливает прежние 3D звуки и loops; reconnect не оставляет висящих лупов.
9. OFFLINE gameplay/audio сохраняют прежний путь; headless rock noise продолжает доходить до AI без SoundManager.

