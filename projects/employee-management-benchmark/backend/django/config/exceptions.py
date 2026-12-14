from rest_framework.views import exception_handler


def custom_exception_handler(exc, context):
    response = exception_handler(exc, context)

    if response is None:
        return None

    detail = response.data

    if isinstance(detail, dict) and "detail" in detail:
        message = str(detail["detail"])
        errors = {"detail": [message]}
    elif isinstance(detail, dict):
        message = "Validation failed."
        errors = detail
    else:
        message = "Request failed."
        errors = {"detail": detail}

    response.data = {
        "success": False,
        "message": message,
        "errors": errors,
    }

    return response