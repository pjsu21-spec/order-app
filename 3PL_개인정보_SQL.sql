-- ════════════════════════════════════════════════════════════════════
-- 3PL 받는 사람 개인정보(이름·전화·주소·배송 요청사항) 서버 잠금
--   · 사용자에 「3PL 개인정보」 권한 칸(access_pii) 추가 — 관리자 → 사용자 관리에서 켜고 끔
--   · 개인정보 저장(kv 'tpl-pii:…')과 3PL 업체 원본 엑셀(kv 'orig-file-p:…')은
--     관리자 또는 「3PL 개인정보」 권한자만 읽기·수정·삭제 (새 줄 넣기는 지금처럼 발주 권한이면 됨)
--   · 매일 새벽 4:20(한국 시간) 날짜가 30일 지난 개인정보·3PL 원본 엑셀을 서버에서 삭제
--   · 테스트 모드 사본(test:…)도 같은 규칙
-- ※ 먼저 관리자 화면에서 발주 입력 맨 아래 「🔒 기존 자료 나누기」를 누른 뒤 실행하세요.
-- 실행 위치: 【통합 시스템 서버】(rsgbqlrxtexknhsvkroc) → SQL Editor → 전체 붙여넣고 Run.
-- 여러 번 실행해도 안전합니다. 되돌리기: 3PL_개인정보_되돌리기_SQL.sql
-- ════════════════════════════════════════════════════════════════════
begin;

-- 1) 권한 칸
alter table public.users add column if not exists access_pii boolean not null default false;

-- 2) 사용자 권한 수정 함수가 새 칸을 받도록 (기존 항목은 그대로)
create or replace function public.app_admin_update_user(p_token text, p_id text, p_fields jsonb)
returns jsonb
language plpgsql security definer set search_path = public, extensions
as $$
declare
  u public.users; k text;
  allowed text[] := array['display_name','department','role','is_active','access_order','access_sorting','sorting_master_edit',
                          'access_files','access_cost','access_sample','readonly_order','readonly_sorting','readonly_files',
                          'perm_plan','perm_invoice','access_shop','access_pii'];
begin
  select * into u from public._app_user_by_token(p_token);
  if not found or u.role <> 'admin' then return jsonb_build_object('error', 'forbidden'); end if;
  for k in select jsonb_object_keys(p_fields) loop
    if not (k = any(allowed)) then return jsonb_build_object('error', 'bad_field', 'field', k); end if;
  end loop;
  update public.users set
    display_name        = case when p_fields ? 'display_name' then p_fields->>'display_name' else display_name end,
    department          = case when p_fields ? 'department' then nullif(trim(p_fields->>'department'), '') else department end,
    role                = case when p_fields ? 'role' then (case when p_fields->>'role' = 'admin' then 'admin' else 'staff' end) else role end,
    is_active           = case when p_fields ? 'is_active' then (p_fields->>'is_active')::boolean else is_active end,
    access_order        = case when p_fields ? 'access_order' then (p_fields->>'access_order')::boolean else access_order end,
    access_sorting      = case when p_fields ? 'access_sorting' then (p_fields->>'access_sorting')::boolean else access_sorting end,
    sorting_master_edit = case when p_fields ? 'sorting_master_edit' then (p_fields->>'sorting_master_edit')::boolean else sorting_master_edit end,
    access_files        = case when p_fields ? 'access_files' then (p_fields->>'access_files')::boolean else access_files end,
    access_cost         = case when p_fields ? 'access_cost' then (p_fields->>'access_cost')::boolean else access_cost end,
    access_sample       = case when p_fields ? 'access_sample' then p_fields->>'access_sample' else access_sample end,
    readonly_order      = case when p_fields ? 'readonly_order' then (p_fields->>'readonly_order')::boolean else readonly_order end,
    readonly_sorting    = case when p_fields ? 'readonly_sorting' then (p_fields->>'readonly_sorting')::boolean else readonly_sorting end,
    readonly_files      = case when p_fields ? 'readonly_files' then (p_fields->>'readonly_files')::boolean else readonly_files end,
    perm_plan           = case when p_fields ? 'perm_plan' then (case when p_fields->>'perm_plan' in ('none','read','full') then p_fields->>'perm_plan' else null end) else perm_plan end,
    perm_invoice        = case when p_fields ? 'perm_invoice' then (case when p_fields->>'perm_invoice' in ('none','read','full') then p_fields->>'perm_invoice' else null end) else perm_invoice end,
    access_shop         = case when p_fields ? 'access_shop' then coalesce((p_fields->>'access_shop')::boolean, false) else access_shop end,
    access_pii          = case when p_fields ? 'access_pii' then coalesce((p_fields->>'access_pii')::boolean, false) else access_pii end
  where id::text = p_id;
  if not found then return jsonb_build_object('error', 'not_found'); end if;
  if p_fields ? 'is_active' and (p_fields->>'is_active')::boolean = false then
    delete from public.sessions where user_id::text = p_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.app_admin_update_user(text, text, jsonb) from public;
grant execute on function public.app_admin_update_user(text, text, jsonb) to anon, authenticated;

-- 3) 이 사용자가 3PL 개인정보를 볼 수 있는지: 관리자 또는 「3PL 개인정보」 권한
create or replace function public._app_pii_read()
returns boolean
language sql stable security definer set search_path = public, extensions
as $$
  select coalesce((u ->> 'role') = 'admin' or (u ->> 'access_pii') = 'true', false)
  from (select public._app_req_user() as u) s
$$;
revoke all on function public._app_pii_read() from public;
grant execute on function public._app_pii_read() to anon, authenticated;

-- 4) 제한 규칙 (restrictive — 기존 규칙과 '그리고'). 넣기(insert)는 기존 규칙 그대로
drop policy if exists app_pii_sel on public.kv_store;
drop policy if exists app_pii_upd on public.kv_store;
drop policy if exists app_pii_del on public.kv_store;
create policy app_pii_sel on public.kv_store as restrictive for select
  using (regexp_replace(key, '^test:', '') !~ '^(tpl-pii:|orig-file-p:)' or (select public._app_pii_read()));
create policy app_pii_upd on public.kv_store as restrictive for update
  using (regexp_replace(key, '^test:', '') !~ '^(tpl-pii:|orig-file-p:)' or (select public._app_pii_read()))
  with check (regexp_replace(key, '^test:', '') !~ '^(tpl-pii:|orig-file-p:)' or (select public._app_pii_read()));
create policy app_pii_del on public.kv_store as restrictive for delete
  using (regexp_replace(key, '^test:', '') !~ '^(tpl-pii:|orig-file-p:)' or (select public._app_pii_read()));

commit;

-- 5) 매일 04:20(한국 시간 = UTC 19:20) 날짜가 30일 지난 개인정보·3PL 원본 엑셀 삭제
select cron.unschedule(jobid) from cron.job where jobname = 'tpl-pii-cleanup';
select cron.schedule('tpl-pii-cleanup', '20 19 * * *', $$
  delete from public.kv_store
  where key ~ '^(test:)?(tpl-pii|orig-file-p):[0-9]{4}-[0-9]{2}-[0-9]{2}:'
    and substring(key from '[0-9]{4}-[0-9]{2}-[0-9]{2}')::date < (now() at time zone 'Asia/Seoul')::date - 30
$$);

-- 6) 확인: 앞의 세 칸이 true 면 정상입니다. (마지막 칸은 따로 저장된 받는 사람 정보 수 — 나누기를 했으면 0보다 큼)
select
  exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'users' and column_name = 'access_pii') as "권한 칸",
  (select count(*) = 3 from pg_policies where schemaname = 'public' and tablename = 'kv_store' and policyname in ('app_pii_sel', 'app_pii_upd', 'app_pii_del')) as "잠금 규칙",
  exists (select 1 from cron.job where jobname = 'tpl-pii-cleanup' and active) as "30일 자동 삭제",
  (select count(*) from public.kv_store where key like 'tpl-pii:%') as "따로 저장된 정보 수";
