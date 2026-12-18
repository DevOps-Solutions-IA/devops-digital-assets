CREATE ROLE lab_bank_statement LOGIN IN ROLE dda_statement_source;
CREATE ROLE lab_provider_statement LOGIN IN ROLE dda_statement_source;
INSERT INTO settlement.feed VALUES ('lab_bank_statement','a','BANK',true),('lab_provider_statement','a','PROVIDER',true);
