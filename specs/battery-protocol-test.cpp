#include "LabProtocol.h"
#include "Battery.h"
#include <cassert>
using namespace pocketlab;
int main() {
    for (std::string payload : {"{}", "{\"percent\":1}"}) {
        std::string body = "{\"v\":1,\"type\":\"request\",\"id\":\"b\",\"command\":\"device.battery\",\"payload\":" + payload + "}";
        JSON json;
        Request r;
        assert(json.parse(body.data(),body.size()));
        assert(decodeRequest(json,r) == (payload == "{}" ? RequestResult::valid : RequestResult::invalidPayload));
        assert(r.command == Command::battery);
    }
    assert(batteryPayload(0) == "{\"percent\":0}");
    assert(batteryPayload(100) == "{\"percent\":100}");
    assert(batteryPayload(42) == "{\"percent\":42}");
    for (int i : {-2,-1,101}) assert(batteryPayload(i).empty());
}
