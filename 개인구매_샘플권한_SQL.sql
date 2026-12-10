-- 직원 개인구매: 샘플 신청 권한(신청 · 주문 취합)이 있으면 발주 권한이 읽기 전용이어도 저장되게 (2026-12-11)
--   개인구매가 저장되는 자료: 발주(orders-by-date) · 3PL 줄(thirdparty-lineitems) · 사내관리번호(internal-order-counters)
--   · 비고/샘플(order-extras-by-date) · 업체(companies) · 받는 사람 정보 새로 넣기(tpl-pii:…, 고치기·지우기는 지금처럼 개인정보 권한자만)
--   그 밖의 규칙은 지금과 같음. Supabase SQL Editor 에서 한 번 실행하세요.
begin;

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
      or p_key like 'tpl-pii:%'
      then public._app_level('order') = 'full' or public._app_level('sample') in ('request', 'collect')             -- 발주 자료 + 개인구매(샘플 신청 권한)
    else public._app_level('order') = 'full'                                                                         -- 그 밖의 발주자동화 자료
  end
$$;
grant execute on function public._app_kv_writable(text) to anon, authenticated;

commit;

-- 확인: '개인구매(샘플 신청 권한)' 문구가 들어 있으면 정상 (true)
select pg_get_functiondef('public._app_kv_writable(text)'::regprocedure) like '%개인구매(샘플 신청 권한)%' as "적용됨";
