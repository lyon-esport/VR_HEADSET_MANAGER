-- Forget what was pushed to one kiosk: once it moved or went unavailable the
-- page it shows is unknown.
UPDATE kiosks SET pushed_url = '', last_pushed_at = ''
 WHERE id = @id AND (pushed_url <> '' OR last_pushed_at <> '');
