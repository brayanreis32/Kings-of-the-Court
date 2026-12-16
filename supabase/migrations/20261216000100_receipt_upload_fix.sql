-- =====================================================================
-- KINGS OF THE COURT — 1600 FIX: PAYMENT RECEIPT UPLOAD
-- Storage uploads with upsert need INSERT + SELECT + UPDATE permission.
-- payment-receipts had no UPDATE policy, so captains got "permission
-- denied" when sending the receipt. The app now uploads receipts without
-- upsert (each file has a unique name) and the policy below also allows it.
-- =====================================================================
drop policy if exists kotc_receipts_update on storage.objects;
create policy kotc_receipts_update on storage.objects for update to authenticated
  using (bucket_id = 'payment-receipts'
         and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))))
  with check (bucket_id = 'payment-receipts'
              and (private.is_admin() or private.is_team_captain(private.try_uuid((storage.foldername(name))[1]))));
