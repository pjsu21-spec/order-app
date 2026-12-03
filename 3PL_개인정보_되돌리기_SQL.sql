-- 3PL_개인정보_SQL.sql 되돌리기 (문제가 생겼을 때만)
--   서버 잠금 규칙과 30일 자동 삭제만 풉니다. 권한 칸(access_pii)·따로 저장된 정보는 그대로 둡니다.
drop policy if exists app_pii_sel on public.kv_store;
drop policy if exists app_pii_upd on public.kv_store;
drop policy if exists app_pii_del on public.kv_store;
select cron.unschedule(jobid) from cron.job where jobname = 'tpl-pii-cleanup';
select 'reverted' as 결과;
