
import boto3
import snowflake.connector

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import (
    Encoding,
    PrivateFormat,
    NoEncryption,
)

AWS_REGION = "eu-central-1"

SSM_PRIVATE_KEY = (
    "/production/cdebite/ha-snowflake/private-key"
)

SSM_PRIVATE_KEY_PASSPHRASE = (
    "/production/cdebite/ha-snowflake/private-key-passphrase"
)

SNOWFLAKE_CONFIG = {
    "account": "EIURJTF-MP05231",
    "user": "OLASHILEAYOMI23@GMAIL.COM",
    "warehouse": "COMPUTE_WH",
    "role": "ACCOUNTADMIN",
    "authenticator": "SNOWFLAKE_JWT",
}


def get_private_key_bytes():
    """Retrieve and decrypt the RSA private key using SSM."""

    ssm = boto3.client("ssm", region_name=AWS_REGION)

    response = ssm.get_parameters(
        Names=[
            SSM_PRIVATE_KEY,
            SSM_PRIVATE_KEY_PASSPHRASE,
        ],
        WithDecryption=True,
    )

    parameters = {
        item["Name"]: item["Value"]
        for item in response["Parameters"]
    }

    if len(parameters) != 2:
        raise RuntimeError(
            "Could not retrieve both Snowflake credentials."
        )

    private_key_pem = parameters[SSM_PRIVATE_KEY].encode()
    passphrase = parameters[
        SSM_PRIVATE_KEY_PASSPHRASE
    ].encode()

    private_key = serialization.load_pem_private_key(
        private_key_pem,
        password=passphrase,
    )

    return private_key.private_bytes(
        encoding=Encoding.DER,
        format=PrivateFormat.PKCS8,
        encryption_algorithm=NoEncryption(),
    )


def get_snowflake_connection():
    """Establish a Snowflake connection using RSA authentication."""

    private_key_bytes = get_private_key_bytes()

    return snowflake.connector.connect(
        **SNOWFLAKE_CONFIG,
        private_key=private_key_bytes,
    )
