
import json

import boto3
import psycopg
from psycopg.rows import dict_row

# AWS configuration
AWS_REGION = "eu-central-1"
SSM_PARAMETER = "/production/supabase/database/credentials"


def get_connection():
    """
    Retrieve Supabase credentials from AWS SSM
    and return a PostgreSQL connection.
    """

    ssm = boto3.client(
        "ssm",
        region_name=AWS_REGION
    )

    response = ssm.get_parameter(
        Name=SSM_PARAMETER,
        WithDecryption=True
    )

    credentials = json.loads(
        response["Parameter"]["Value"]
    )

    conn = psycopg.connect(
        host=credentials["host"],
        dbname=credentials["database_name"],
        user=credentials["username"],
        password=credentials["password"],
        port=5432,
        sslmode="require",
        connect_timeout=15,
        row_factory=dict_row
    )

    return conn
