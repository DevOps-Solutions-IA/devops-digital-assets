\set ON_ERROR_STOP on
CREATE ROLE lab_wallet_verifier LOGIN IN ROLE dda_wallet_verifier;
CREATE ROLE lab_bank_observer LOGIN IN ROLE dda_bank_observer;
CREATE ROLE lab_settler LOGIN IN ROLE dda_lab_settler;
INSERT INTO settlement.source VALUES ('lab_wallet_verifier','a','WALLET',true),('lab_bank_observer','a','BANK',true),('lab_settler','a','SIMULATOR',true);
INSERT INTO ledger.account VALUES ('a','client_external','USD','CLIENT_EXTERNAL_OBSERVATION'),('a','client_clearing','USD','CLIENT_CLEARING');
