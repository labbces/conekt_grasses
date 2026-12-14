# Setting up MariaDB and the Flask configuration

This page summarizes the database setup. The complete, tested installation guide is in the
`README.md` file at the root of the repository.

## Database user and databases

As MariaDB root (`sudo mariadb`). Replace `YOUR_DB_PASSWORD` with a password of your choice; the same
password goes into `CoNekT/config.py`.

```sql
CREATE USER 'conekt_grasses_admin'@'localhost' IDENTIFIED BY 'YOUR_DB_PASSWORD';

CREATE DATABASE conekt_grasses_db      CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE conekt_grasses_db_test CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db.*      TO 'conekt_grasses_admin'@'localhost';
GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db_test.* TO 'conekt_grasses_admin'@'localhost';
GRANT FILE ON *.* TO 'conekt_grasses_admin'@'localhost';
```

If the database already exists with another collation:

```sql
ALTER DATABASE conekt_grasses_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
```

The tests use the same user and password as `CoNekT/config.py`, with the `conekt_grasses_db_test`
database (or the URI in the `CONEKT_TEST_DATABASE_URI` environment variable). They delete all tables
of that database, so its name must end with `_test`.

Set `max_allowed_packet = 512M` in the `[mysqld]` section of the MariaDB configuration
(e.g. `/etc/mysql/mariadb.conf.d/50-server.cnf`) and restart MariaDB.

## Flask configuration file

From the repository root:

```bash
cd CoNekT/
cp config.template.py config.py
```

In `config.py`, set the connection:

    SQLALCHEMY_DATABASE_URI = 'mysql+pymysql://conekt_grasses_admin:YOUR_DB_PASSWORD@localhost/conekt_grasses_db'

On a production server also set `DEBUG = False`, `TESTING = False` and a fixed random `SECRET_KEY`.

## Creating the tables

From the `CoNekT/` folder (where `run.py` is), with the virtual environment active:

```bash
export FLASK_APP=run.py
flask initdb
```

The `CoNekT/migrations/` folder is versioned in the repository; do not delete it.
See the [Alembic Migration Guide](migrations.md) for schema changes.

## Running the web application

From the repository root:

```bash
./run
```
