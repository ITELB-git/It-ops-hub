-- ITMS: the company's own payment request form ("تصديق مالي").
--
-- The form is printed by the app in the company's layout for both purchases
-- (vendor_inquiries) and monthly bills (telecom_bills). Only the company is
-- chosen when it is filled; the rest comes from the invoice, except the
-- beneficiary's account number, which the requester types (and which is
-- remembered on the vendor for the next time).
--
-- vendors.bank_account          : the beneficiary account last given for this vendor
--                                 (free text: number, bank, or "pay via bank app").
-- vendors.payment_company       : group company (lookup 'company') last used.
-- *.payment_company / payment_account : what was printed on that request.

alter table vendors add column if not exists bank_account text;
alter table vendors add column if not exists payment_company text;

alter table telecom_bills add column if not exists payment_company text;
alter table telecom_bills add column if not exists payment_account text;

alter table vendor_inquiries add column if not exists payment_company text;
alter table vendor_inquiries add column if not exists payment_account text;

-- The layout lives in the app now; the reserved column is not needed.
alter table org_settings drop column if exists payment_request_template;
