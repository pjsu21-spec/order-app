-- ════════════════════════════════════════════════════════════════════
-- 직원 개인구매 신청내역 (2026-12-14)
--   화면이 개인구매를 넣을 때 신청서를 kv 'pp-req:<납품일>:<id>' 에 따로 남깁니다.
--   (발주취합 · 3PL에서 줄이 지워져도 신청서로 [다시 가져오기])
--   · 저장: 발주 권한(전체) 또는 샘플 신청 권한(신청 · 주문 취합)
--   · 읽기 · 수정 · 삭제: 신청자 본인 · 관리자 · 샘플 '주문 취합' · 「3PL 개인정보」 권한자만
--     (신청서에 받는 사람 연락처 · 주소가 들어 있으므로 다른 직원은 볼 수 없음)
--   · 매일 04:25(한국 시간) 납품일이 30일 지난 신청서에서 받는 사람 정보를 지움 (품목 · 수량 · 신청자는 남음)
-- 실행 위치: 【통합 시스템 서버】(rsgbqlrxtexknhsvkroc) → SQL Editor → 전체 붙여넣고 Run.
-- 여러 번 실행해도 안전합니다. 이 SQL을 실행하기 전에는 신청내역이 저장되지 않습니다 (발주 입력은 지금처럼 됨).
-- ════════════════════════════════════════════════════════════════════
begin;

-- 1) 저장 권한: pp-req: 를 개인구매 자료에 추가 (나머지 규칙은 지금과 같음)
create or replace function public._app_kv_writable(p_key text)
returns boolean
language sql stable security definer set search_path = public, extensions
as $$
  select case
    when p_key like 'test:%' then public._app_uid() is not null                                                      -- 테스트 모드 사본 (운영과 분리)
    when p_key in ('dept-perms', 'home-tile-order') then public._app_level('admin') = 'full'                       -- 관리자 화면에서만 저장
    when p_key ~ '^(ship-plan-|prod-plan-|prod-seq-routine|mat-auto-)' then public._app_level('plan') = 'full'       -- 생산/물류
    when p_key in ('previous-stock', 'raw-materials', 'raw-material-usage') then public._app_level('plan') = 'full'  -- 전일 재고·원물 재고 (생산/물류)
    when p_key ~ '^mat-(led-|master$|bom$)' then public._app_level('order') = 'full' or public._app_level('plan') = 'full'   -- 자재 기록·마스터·정전개
    when p_key ~ '^(statement-|shipdoc-)' then public._app_level('invoice') = 'full'                                 -- 송장/명세서
    when p_key ~ '^sorting-' then public._app_level('sorting_master') = 'full'                                       -- 원물선별 설정 (원물 종류 등)
    when p_key in ('orders-by-date', 'thirdparty-lineitems', 'internal-order-counters', 'order-extras-by-date', 'companies')
      or p_key like 'tpl-pii:%' or p_key like 'pp-req:%'
      then public._app_level('order') = 'full' or public._app_level('sample') in ('request', 'collect')             -- 발주 자료 + 개인구매(샘플 신청 권한) + 개인구매 신청내역
    else public._app_level('order') = 'full'                                                                         -- 그 밖의 발주자동화 자료
  end
$$;
grant execute on function public._app_kv_writable(text) to anon, authenticated;

-- 2) 이 신청서를 볼 · 고칠 수 있는지: 관리자 · 샘플 주문 취합 · 3PL 개인정보 권한자, 또는 신청서의 uid 가 본인
create or replace function public._app_ppreq_ok(p_val text)
returns boolean
language plpgsql stable security definer set search_path = public, extensions
as $$
declare
  u jsonb := public._app_req_user();
  owner text;
begin
  if u ->> 'role' = 'admin' or u ->> 'access_sample' = 'collect' or u ->> 'access_pii' = 'true' then return true; end if;
  begin
    owner := (p_val::jsonb) ->> 'uid';
  exception when others then
    return false;
  end;
  return owner is not null and owner = u ->> 'id';
end;
$$;
revoke all on function public._app_ppreq_ok(text) from public;
grant execute on function public._app_ppreq_ok(text) to anon, authenticated;

-- 3) 제한 규칙 (restrictive — 기존 규칙과 '그리고')
drop policy if exists app_ppreq_sel on public.kv_store;
drop policy if exists app_ppreq_ins on public.kv_store;
drop policy if exists app_ppreq_upd on public.kv_store;
drop policy if exists app_ppreq_del on public.kv_store;
create policy app_ppreq_sel on public.kv_store as restrictive for select
  using (regexp_replace(key, '^test:', '') not like 'pp-req:%' or public._app_ppreq_ok(value));
create policy app_ppreq_ins on public.kv_store as restrictive for insert
  with check (regexp_replace(key, '^test:', '') not like 'pp-req:%' or public._app_ppreq_ok(value));
create policy app_ppreq_upd on public.kv_store as restrictive for update
  using (regexp_replace(key, '^test:', '') not like 'pp-req:%' or public._app_ppreq_ok(value))
  with check (regexp_replace(key, '^test:', '') not like 'pp-req:%' or public._app_ppreq_ok(value));
create policy app_ppreq_del on public.kv_store as restrictive for delete
  using (regexp_replace(key, '^test:', '') not like 'pp-req:%' or public._app_ppreq_ok(value));

commit;

-- 4) 매일 04:25(한국 시간 = UTC 19:25) 납품일 30일 지난 신청서에서 받는 사람 정보 삭제
select cron.unschedule(jobid) from cron.job where jobname = 'pp-req-pii-cleanup';
select cron.schedule('pp-req-pii-cleanup', '25 19 * * *', $$
  update public.kv_store
     set value = ((value::jsonb - 'recvName' - 'recvPhone' - 'recvAddr' - 'recvNote') || '{"piiGone": true}'::jsonb)::text,
         updated_at = now()
   where key ~ '^(test:)?pp-req:[0-9]{4}-[0-9]{2}-[0-9]{2}:'
     and value like '{%'
     and value like '%"recvPhone"%'
     and substring(key from '[0-9]{4}-[0-9]{2}-[0-9]{2}')::date < (now() at time zone 'Asia/Seoul')::date - 30
$$);

-- 5) 확인: 세 칸 모두 true 면 정상입니다.
select
  pg_get_functiondef('public._app_kv_writable(text)'::regprocedure) like '%pp-req:%' as "저장 권한",
  (select count(*) = 4 from pg_policies where schemaname = 'public' and tablename = 'kv_store' and policyname like 'app_ppreq_%') as "읽기 제한",
  exists (select 1 from cron.job where jobname = 'pp-req-pii-cleanup' and active) as "30일 정보 삭제";
