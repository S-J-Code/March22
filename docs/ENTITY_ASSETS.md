# March22 · Предметы и звуки шахты

Набор от 21.12.2026 к [плану v0.3](ENTITY_DESIGN.md). Готовы 14 статических GLB и 52 звуковых файла. Игровой SoundManager регистрирует все 52 файла по списку в [entity.json](../data/entity.json). Проверка загрузки входит в [audio_integration_check](../tests/audio_integration_check.gd).

## Модели

[Исходник Blender 5.2](../animation_sources/entity_items.blend) содержит все предметы и упакованные текстуры. В [папке моделей](../assets/models/entity_items/) каждый предмет лежит отдельно. В GLB единица равна метру, верх направлен по +Y, лицевая сторона по +Z. Файлы `.glb.import` оставляют изображения внутри ресурса при импорте Godot.

| Аспект | В стене шахты | В переносной раме | Печать |
|---|---|---|---|
| Порода · оранжевый | [node_strata.glb](../assets/models/entity_items/node_strata.glb) | [cargo_strata.glb](../assets/models/entity_items/cargo_strata.glb) | [seal_strata.glb](../assets/models/entity_items/seal_strata.glb) |
| Паразит · жёлто-зелёный | [node_parasite.glb](../assets/models/entity_items/node_parasite.glb) | [cargo_parasite.glb](../assets/models/entity_items/cargo_parasite.glb) | [seal_parasite.glb](../assets/models/entity_items/seal_parasite.glb) |
| Жнец · малиновый | [node_reaper.glb](../assets/models/entity_items/node_reaper.glb) | [cargo_reaper.glb](../assets/models/entity_items/cargo_reaper.glb) | [seal_reaper.glb](../assets/models/entity_items/seal_reaper.glb) |
| Тьма · бирюзовый | [node_darkness.glb](../assets/models/entity_items/node_darkness.glb) | [cargo_darkness.glb](../assets/models/entity_items/cargo_darkness.glb) | [seal_darkness.glb](../assets/models/entity_items/seal_darkness.glb) |

- У настенного Узла образец `_Sample` отделён от окружающей породы `_HostRock`. При извлечении можно оставить породу в стене. У груза образец отделён от рамы `_Cradle`. Начало координат настенного Узла в центре крепления, груза у основания, Печати в центре диска.
- [predecessor_tag.glb](../assets/models/entity_items/predecessor_tag.glb) — металлический жетон предшественника с номером 22 и кольцами.
- [cocoon_altar.glb](../assets/models/entity_items/cocoon_altar.glb) — отдельная панель для обратной стороны «Кокона». Корпус `cocoon_altar_Altar`, подсветка печи `cocoon_altar_Furnace` и пять индикаторов `cocoon_altar_Lamp_1` … `cocoon_altar_Lamp_5` разделены. Гнёзда слева направо соответствуют строкам таблицы.

Для обратной засыпки предусмотрена обычная порода шахты. Дополнительной геометрии для перекрытия тоннеля нет.

## Звук

[Папка звуков](../assets/sfx/entity_events/) · 52 WAV · 2 мин 22,5 с суммарно · PCM 16 бит · 44,1 кГц · моно для пространственного воспроизведения. Все звуки синтезированы, включая дыхание. Цифры в конце имени обозначают взаимозаменяемые варианты. Длительность указана при исходной скорости. Зацикливание отключено.

Безопасный ответ стены обрывается после стуков и осыпи. В предупреждении о засыпке после двух стуков на 0,79 с начинается протяжный вдох. Поток щебня и окончания записаны раздельно. Если игрок сорвал засыпку, поток можно остановить и воспроизвести только остаточную осыпь. Такой же выбор исхода предусмотрен для вселения и гашения огня.

### Стена, засыпка и пробуждение

| Событие | Файлы | Секунд на файл |
|---|---|---:|
| Безопасный ответ породы | [ent_wall_reply_01.wav](../assets/sfx/entity_events/ent_wall_reply_01.wav) · [ent_wall_reply_02.wav](../assets/sfx/entity_events/ent_wall_reply_02.wav) · [ent_wall_reply_03.wav](../assets/sfx/entity_events/ent_wall_reply_03.wav) · [ent_wall_reply_04.wav](../assets/sfx/entity_events/ent_wall_reply_04.wav) | 1,94 |
| Предупреждение об угрозе | [ent_backfill_warning.wav](../assets/sfx/entity_events/ent_backfill_warning.wav) | 2 |
| Поток щебня | [ent_gravel_flow_01.wav](../assets/sfx/entity_events/ent_gravel_flow_01.wav) · [ent_gravel_flow_02.wav](../assets/sfx/entity_events/ent_gravel_flow_02.wav) · [ent_gravel_flow_03.wav](../assets/sfx/entity_events/ent_gravel_flow_03.wav) | 5 |
| Проход перекрыт | [ent_backfill_close_01.wav](../assets/sfx/entity_events/ent_backfill_close_01.wav) · [ent_backfill_close_02.wav](../assets/sfx/entity_events/ent_backfill_close_02.wav) | 1,92 |
| Засыпка сорвана | [ent_backfill_stop_01.wav](../assets/sfx/entity_events/ent_backfill_stop_01.wav) · [ent_backfill_stop_02.wav](../assets/sfx/entity_events/ent_backfill_stop_02.wav) | 1,43 |
| Пробуждение в «Коконе», камни на металле | [ent_pod_wake_01.wav](../assets/sfx/entity_events/ent_pod_wake_01.wav) · [ent_pod_wake_02.wav](../assets/sfx/entity_events/ent_pod_wake_02.wav) | 3,3 |

### Вселение и свет

| Событие | Файлы | Секунд на файл |
|---|---|---:|
| Сгусток ищет носителя | [ent_possession_seek_01.wav](../assets/sfx/entity_events/ent_possession_seek_01.wav) · [ent_possession_seek_02.wav](../assets/sfx/entity_events/ent_possession_seek_02.wav) | 3 |
| Захват носителя | [ent_possession_bind_01.wav](../assets/sfx/entity_events/ent_possession_bind_01.wav) · [ent_possession_bind_02.wav](../assets/sfx/entity_events/ent_possession_bind_02.wav) | 1,6 |
| Отрыв от носителя | [ent_possession_leave_01.wav](../assets/sfx/entity_events/ent_possession_leave_01.wav) · [ent_possession_leave_02.wav](../assets/sfx/entity_events/ent_possession_leave_02.wav) | 1,3 |
| Разрушение сгустка светом | [ent_possession_break_01.wav](../assets/sfx/entity_events/ent_possession_break_01.wav) · [ent_possession_break_02.wav](../assets/sfx/entity_events/ent_possession_break_02.wav) | 1,74 |
| Гашение файера за 3 с | [ent_flare_starve_short.wav](../assets/sfx/entity_events/ent_flare_starve_short.wav) | 3 |
| Гашение за 4 с | [ent_flare_starve_mid.wav](../assets/sfx/entity_events/ent_flare_starve_mid.wav) | 4 |
| Гашение за 5 с | [ent_flare_starve_long.wav](../assets/sfx/entity_events/ent_flare_starve_long.wav) | 5 |
| Огонь погас | [ent_flare_out.wav](../assets/sfx/entity_events/ent_flare_out.wav) | 1,65 |
| Огонь удалось сохранить | [ent_flare_saved.wav](../assets/sfx/entity_events/ent_flare_saved.wav) | 1,78 |

### Узлы, Печати и предметы

| Событие | Файлы | Секунд на файл |
|---|---|---:|
| Извлечение Узла | [ent_node_extract.wav](../assets/sfx/entity_events/ent_node_extract.wav) | 2,25 |
| Лишний шаг после остановки носильщика | [ent_cargo_step_01.wav](../assets/sfx/entity_events/ent_cargo_step_01.wav) · [ent_cargo_step_02.wav](../assets/sfx/entity_events/ent_cargo_step_02.wav) · [ent_cargo_step_03.wav](../assets/sfx/entity_events/ent_cargo_step_03.wav) | 1,37 |
| Разрушение Узла | [ent_node_shatter.wav](../assets/sfx/entity_events/ent_node_shatter.wav) | 2,83 |
| Подбор жетона | [ent_tag_pickup.wav](../assets/sfx/entity_events/ent_tag_pickup.wav) | 1,24 |
| Сожжение в печи | [ent_altar_burn.wav](../assets/sfx/entity_events/ent_altar_burn.wav) | 3,08 |
| Порода · пульсация Узла | [ent_node_pulse_strata.wav](../assets/sfx/entity_events/ent_node_pulse_strata.wav) | 2,85 |
| Порода · из аккорда исчезает голос аспекта | [ent_seal_set_strata.wav](../assets/sfx/entity_events/ent_seal_set_strata.wav) | 3,55 |
| Паразит · пульсация Узла | [ent_node_pulse_parasite.wav](../assets/sfx/entity_events/ent_node_pulse_parasite.wav) | 2,85 |
| Паразит · из аккорда исчезает голос аспекта | [ent_seal_set_parasite.wav](../assets/sfx/entity_events/ent_seal_set_parasite.wav) | 3,55 |
| Жнец · пульсация Узла | [ent_node_pulse_reaper.wav](../assets/sfx/entity_events/ent_node_pulse_reaper.wav) | 2,85 |
| Жнец · из аккорда исчезает голос аспекта | [ent_seal_set_reaper.wav](../assets/sfx/entity_events/ent_seal_set_reaper.wav) | 3,55 |
| Тьма · пульсация Узла | [ent_node_pulse_darkness.wav](../assets/sfx/entity_events/ent_node_pulse_darkness.wav) | 2,85 |
| Тьма · из аккорда исчезает голос аспекта | [ent_seal_set_darkness.wav](../assets/sfx/entity_events/ent_seal_set_darkness.wav) | 3,55 |

### Прилив, поверхность и глубины

| Событие | Файлы | Секунд на файл |
|---|---|---:|
| Предвестник Прилива | [ent_tide_warning.wav](../assets/sfx/entity_events/ent_tide_warning.wav) | 4,53 |
| Волна Прилива | [ent_tide_wave_01.wav](../assets/sfx/entity_events/ent_tide_wave_01.wav) · [ent_tide_wave_02.wav](../assets/sfx/entity_events/ent_tide_wave_02.wav) | 4,9 |
| «Дыхание» на поверхности | [ent_surface_breath.wav](../assets/sfx/entity_events/ent_surface_breath.wav) | 5,38 |
| «Второй вдох» под полом | [ent_second_breath.wav](../assets/sfx/entity_events/ent_second_breath.wav) | 2,91 |
| −1 · капли | [ent_echo_wet.wav](../assets/sfx/entity_events/ent_echo_wet.wav) | 2,4 |
| −2 · сухой шелест спор | [ent_echo_spores.wav](../assets/sfx/entity_events/ent_echo_spores.wav) | 2,4 |
| −3 · тиканье остывающего камня | [ent_echo_hot.wav](../assets/sfx/entity_events/ent_echo_hot.wav) | 2,4 |
| −4 · отклик кристаллов | [ent_echo_crystal.wav](../assets/sfx/entity_events/ent_echo_crystal.wav) | 2,4 |
| −5 · защёлка «Кокона» | [ent_echo_lock.wav](../assets/sfx/entity_events/ent_echo_lock.wav) | 2,4 |

## Проверка

В отдельном проекте Godot 4.7.2 все 14 сцен созданы из GLB, у каждой найдены сетки и текстуры. Загружены все 52 звуковых ресурса. Проверены заголовки и отсчёты исходных WAV, максимальный пик −1,51 dBFS. Копии в March22 совпадают с проверенными файлами.

В игровых сценах не проверялись посадка панели на «Кокон», свет, масштаб в руках и слышимость на фоне бура. Проверка E‑1 подтвердила загрузку обоих вариантов пробуждения через игровой SoundManager и получение события владельцем в ENet. Сведение проверено только загрузкой ресурсов, без прослушивания в игре.
