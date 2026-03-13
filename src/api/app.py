from flask import Flask, jsonify

app = Flask(__name__)

SERVICES = [
    {
        "id": 1,
        "name": "Flood Risk API",
        "description": "Real-time flood warning and river level monitoring data for rivers and coastal areas across England.",
        "category": "Water",
        "status": "operational",
    },
    {
        "id": 2,
        "name": "Air Quality Monitoring",
        "description": "Measured air quality data from automatic monitoring stations across the UK network.",
        "category": "Air",
        "status": "operational",
    },
    {
        "id": 3,
        "name": "Species Monitoring",
        "description": "UK species abundance trends and biodiversity net gain indicators for nature recovery.",
        "category": "Nature",
        "status": "operational",
    },
    {
        "id": 4,
        "name": "ELMS Payments",
        "description": "Environmental Land Management scheme payment tracking, status, and land parcel data.",
        "category": "Farming",
        "status": "operational",
    },
    {
        "id": 5,
        "name": "Waste Data Flow",
        "description": "Annual waste management reporting for local authorities, businesses, and waste producers.",
        "category": "Waste",
        "status": "maintenance",
    },
    {
        "id": 6,
        "name": "Hedgerow Register",
        "description": "Notifications and records for hedgerow removal proposals and protections in England.",
        "category": "Land",
        "status": "degraded",
    },
]


@app.after_request
def add_cors(response):
    response.headers["Access-Control-Allow-Origin"] = "*"
    response.headers["Access-Control-Allow-Headers"] = "Content-Type"
    return response


@app.get("/health")
def health():
    return jsonify({"status": "ok"})


@app.get("/services")
def services():
    return jsonify(SERVICES)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
