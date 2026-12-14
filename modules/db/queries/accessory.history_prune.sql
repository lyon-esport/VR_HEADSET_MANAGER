-- Drop accessory battery samples older than the metric retention window.
-- Called by Invoke-DbMaintenance next to metric.prune. @cutoff is an ISO-8601
-- UTC timestamp in the format the sampling triggers write.
DELETE FROM accessory_history WHERE ts < @cutoff;