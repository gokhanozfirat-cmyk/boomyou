-- Archive read messages once an hour (on the hour) to keep Disk IO low.
-- A read message can stay in the chat up to ~1h59m; accepted by the owner.
select cron.alter_job(
  (select jobid from cron.job where jobname = 'archive_due_read_messages_every_minute'),
  schedule := '0 * * * *');
