-- Login roles of the services and their group roles (table "Rollen" in the README of Maintenance-DB).
-- Runs as maintenance_migrator after every migrate, so it must be repeatable.
-- The logins share the password of maintenance_migrator: that is the only one CloudNativePG generates.
\set ON_ERROR_STOP on
\getenv password PGPASSWORD

SELECT format('CREATE ROLE %I LOGIN', login)
FROM unnest(ARRAY['maintenance_api', 'maintenance_db_writer']) AS login
WHERE to_regrole(login) IS NULL
\gexec

ALTER ROLE maintenance_api PASSWORD :'password';
ALTER ROLE maintenance_db_writer PASSWORD :'password';

GRANT registry_writer, phase_writer, sensor_health_writer, fatigue_writer, rul_writer TO maintenance_db_writer;

GRANT registry_reader, phase_reader, sensor_health_reader, fatigue_reader, rul_reader,
      maintenance_api_writer, maintenance_api_owner TO maintenance_api;

-- the API's sessions run as maintenance_api_owner and must be able to read the other schemas too
GRANT registry_reader, phase_reader, sensor_health_reader, fatigue_reader, rul_reader TO maintenance_api_owner;
