-- Battery samples of ONE accessory over a time window, oldest first, whatever
-- headset reported them (the history follows the device). Same seed-row shape
-- as metric.window: the newest sample before @since comes first, so a level
-- that held across the whole window still draws a flat line. headset_id is the
-- headset that reported each sample (NULL once that headset was removed).
SELECT ts, value, headset_id FROM (
    SELECT ts, value, headset_id FROM (
        SELECT ts, value, headset_id
        FROM accessory_history
        WHERE accessory_id = @accessory_id AND ts < @since
        ORDER BY ts DESC
        LIMIT 1
    )
    UNION ALL
    SELECT ts, value, headset_id
    FROM accessory_history
    WHERE accessory_id = @accessory_id AND ts >= @since
)
ORDER BY ts ASC;