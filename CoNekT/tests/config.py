"""
Configuration of the tests.
"""
import os
import tempfile

basedir = os.getcwd()

# Flask settings, make sure to set the SECRET_KEY and turn DEBUG and TESTING to False for production
DEBUG = False
TESTING = True
WTF_CSRF_ENABLED = False

SECRET_KEY = "DragonsLiveHere"

# Login settings + admin account
LOGIN_ENABLED = True
ADMIN_PASSWORD = "admin"
ADMIN_EMAIL = "admin@web.com"

# Database settings
# The tests use the same user, password and host as the application
# (CoNekT/config.py), with the database name replaced by TEST_DATABASE_NAME.
# To use another connection, set the environment variable
# CONEKT_TEST_DATABASE_URI, e.g.
#   export CONEKT_TEST_DATABASE_URI='mysql+pymysql://user:pass@localhost/conekt_grasses_db_test'
# The tests drop and re-create every table, so the database name must end
# with "_test"; any other name is refused.
TEST_DATABASE_NAME = "conekt_grasses_db_test"


def _test_database_uri():
    uri = os.environ.get("CONEKT_TEST_DATABASE_URI")
    if not uri:
        app_config = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "config.py")
        if not os.path.isfile(app_config):
            raise RuntimeError(
                "Test database not configured: create CoNekT/config.py "
                "(see the README) or set CONEKT_TEST_DATABASE_URI."
            )
        import importlib.util
        spec = importlib.util.spec_from_file_location("conekt_app_config", app_config)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        app_uri = module.SQLALCHEMY_DATABASE_URI
        # 'dialect://user:pass@host/database?options' -> replace only 'database'
        base, sep, options = app_uri.partition("?")
        uri = base.rsplit("/", 1)[0] + "/" + TEST_DATABASE_NAME + sep + options

    database = uri.partition("?")[0].rsplit("/", 1)[-1]
    if not database.endswith("_test"):
        raise RuntimeError(
            "Refusing to run the tests on database '%s': the tests delete all "
            "tables, so the database name must end with '_test'." % database
        )
    return uri


SQLALCHEMY_DATABASE_URI = _test_database_uri()
SQLALCHEMY_MIGRATE_REPO = os.path.join(basedir, "migration")
SQLALCHEMY_ECHO = False
SQLALCHEMY_TRACK_MODIFICATIONS = False


# Settings for the FTP/bulk data
PLANET_FTP_DATA = tempfile.mkdtemp()

# Settings for Cache
CACHE_TYPE = "null"
CACHE_DEFAULT_TIMEOUT = 600
CACHE_THRESHOLD = 10000
CACHE_NO_NULL_WARNING = True

# Whooshee settings
WHOOSHEE_DIR = tempfile.mkdtemp()
WHOOSHEE_MIN_STRING_LEN = 3
WHOOSHEE_WRITER_TIMEOUT = 2
WHOOSHEE_MEMORY_STORAGE = False
WHOOSHEE_ENABLE_INDEXING = True

# Minify pages when debug is off
MINIFY_PAGE = not DEBUG

TMP_DIR = tempfile.mkdtemp()

# BLAST settings
BLAST_ENABLED = False
BLAST_TMP_DIR = tempfile.mkdtemp()

BLASTP_PATH = ""
BLASTP_DB_PATH = ""
BLASTN_PATH = ""
BLASTN_DB_PATH = ""

BLASTP_CMD = (
    BLASTP_PATH
    + " -db "
    + BLASTP_DB_PATH
    + " -query <IN> -out <OUT> -outfmt 6 -num_threads 1"
)
BLASTN_CMD = (
    BLASTN_PATH
    + " -db "
    + BLASTN_DB_PATH
    + " -query <IN> -out <OUT> -outfmt 6 -num_threads 1"
)

# Debug settings
DEBUG_TB_INTERCEPT_REDIRECTS = False

# Twitter Handle
TWITTER_HANDLE = None
