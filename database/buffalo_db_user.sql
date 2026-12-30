-- Creates the database and the account the application signs in with.
-- Run it as root, once, before buffalo_data.sql.
--
-- <password> is a placeholder: choose one (openssl rand -hex 24) and put the
-- same value in .env, in the project folder, which git ignores. To fill it in
-- without editing this file:
--
--   sed "s/<password>/$BUFFALO_DB_PASS/" database/buffalo_db_user.sql | mysql -uroot -p
--
-- CREATE USER has no IF NOT EXISTS on purpose. With it, a second run would
-- leave the old password in place and still report success.
--
-- The account reads and writes rows and nothing else. It cannot create, alter
-- or drop a table, so a hole in the public site cannot reach the schema. The
-- migrations in bin/ need no more than this on a database loaded from
-- buffalo_data.sql.
--
-- '%' rather than 'localhost': a connection from another container arrives from
-- the Docker gateway, which 'localhost' never matches.

CREATE DATABASE IF NOT EXISTS buffalo9_portal CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE USER 'buffalo_user'@'%' IDENTIFIED BY '<password>';
GRANT SELECT, INSERT, UPDATE, DELETE ON buffalo9_portal.* TO 'buffalo_user'@'%';
