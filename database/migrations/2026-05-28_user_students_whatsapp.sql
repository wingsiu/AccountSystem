-- Phase 3: WhatsApp directory fields on existing user_students (ark database)
-- Does NOT create a new database or new table.
--
-- WHERE TO RUN (schema source of truth):
--   REMOTE (AWS):  ans4u.me:3306  (.env.aws.local) — run ALTER here FIRST
--   LOCAL (MyDS):  ans4u.myds.me:33306 (.env.local) — receives schema via replication/sync
--
-- Before running: backup ark on REMOTE (./scripts/backup-mysql.sh aws)

ALTER TABLE `user_students`
  ADD COLUMN `whatsapp` VARCHAR(32) NULL DEFAULT NULL
    COMMENT 'E.164 or local HK mobile for WhatsApp e.g. 85291234567'
    AFTER `tel_p`,
  ADD COLUMN `whatsapp_name` VARCHAR(128) NULL DEFAULT NULL
    COMMENT 'Display name in WhatsApp / contact list'
    AFTER `whatsapp`,
  ADD COLUMN `whatsapp_updated_at` DATETIME NULL DEFAULT NULL
    COMMENT 'Last time whatsapp fields were set in AccountSystem'
    AFTER `whatsapp_name`;

-- Optional index for admin UI filter (missing WhatsApp)
-- CREATE INDEX `idx_user_students_whatsapp` ON `user_students` (`whatsapp`);
