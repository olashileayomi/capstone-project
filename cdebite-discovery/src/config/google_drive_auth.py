
import json
import boto3

from google.oauth2 import service_account
from googleapiclient.discovery import build

AWS_REGION = "eu-central-1"

SSM_PARAMETER = (
    "/production/cdebite/ha-ggl-drv/service-account-json"
)

SCOPES = [
    "https://www.googleapis.com/auth/drive.readonly"
]


def get_google_drive_service():
    ssm = boto3.client("ssm", region_name=AWS_REGION)

    response = ssm.get_parameter(
        Name=SSM_PARAMETER,
        WithDecryption=True
    )

    service_account_info = json.loads(
        response["Parameter"]["Value"]
    )

    credentials = service_account.Credentials.from_service_account_info(
        service_account_info,
        scopes=SCOPES
    )

    return build(
        "drive",
        "v3",
        credentials=credentials
    )
