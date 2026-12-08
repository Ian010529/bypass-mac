#!/usr/bin/env python3
"""
本地 12306 mock 服务器 —— 用于离线端到端验证下单链路。

实现的是本 App 实际调用到的那些端点，返回值结构对齐真实 12306
（依据官方前端 JS 与实测响应）。

用法:
    python3 Tests/mock_server.py 8899
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

QR_B64 = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "Fixtures", "qr_b64.txt")).read().strip()

STATE = {
    "soldout_left": 0,
    "query_hits": 0,
    "query_times": [],
    # 自动扫码登录：mock 环境默认开启，让流程真实走完但不需要真扫码
    "qr_success": os.environ.get("MOCK_AUTOLOGIN", "1") == "1",
    "repeat_token": "MOCK_REPEAT_TOKEN_1234567890",
    "init_dc_hits": 0,
    "submit_hits": 0,
    "queue_hits": 0,
    "confirm_hits": 0,
    "wait_hits": 0,
    "orders": 0,
    # 让 confirm 成功前允许失败几次，用于测试引擎重试
    "fail_confirm_times": 0,
    "log": [],
}

# 一行真实结构的车次数据（字段 59 个，与真实响应一致）
def make_row(secret="MOCK_SECRET_ABCDEF", code="G1", no="24000G100",
             frm="VNP", to="AOH", start="08:00", arrive="12:30", dur="04:30",
             types="90M0O0W0", srrb=None, yw=None):
    f = [""] * 59
    f[0] = secret
    f[1] = "预订"
    f[2] = no
    f[3] = code
    f[4] = frm
    f[5] = to
    f[6] = frm
    f[7] = to
    f[8] = start
    f[9] = arrive
    f[10] = dur
    f[11] = "Y"
    f[12] = "SECRET2"
    f[13] = "20261209"
    f[14] = "1"
    f[15] = "P1"
    f[16] = "01"
    f[17] = "10"
    f[26] = "有"       # WZ 无座
    f[30] = "有"       # O 二等座
    f[31] = "12"       # M 一等座
    f[32] = "3"        # 9 商务座
    f[34] = types
    if srrb is not None:
        f[28] = srrb      # 动卧车：28 列 = 动卧
    if yw is not None:
        f[28] = yw
    return "|".join(f)


def fmt_json(obj):
    return json.dumps(obj, ensure_ascii=False).encode("utf-8")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass  # 安静

    # ---------- 工具 ----------
    def _send(self, body: bytes, code=200, ctype="application/json;charset=UTF-8"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _json(self, obj, code=200):
        self._send(fmt_json(obj), code)

    def _read_body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n).decode("utf-8", "replace") if n else ""
        return {k: v[0] for k, v in parse_qs(raw, keep_blank_values=True).items()}

    # ---------- 路由 ----------
    def do_HEAD(self):
        self.send_response(200)
        self.send_header("Date", "Mon, 07 Dec 2026 07:00:00 GMT")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        u = urlparse(self.path)
        path, q = u.path, {k: v[0] for k, v in parse_qs(u.query).items()}
        STATE["log"].append(("GET", path, q))

        # 起售时间（形状与 12306 一致：data 是数组）
        if "queryAllCacheSaleTime" in path:
            rows = []
            for name, tele, t in [
                ("北京南", "VNP", "1245"), ("北京", "BJP", "1000"),
                ("北京西", "BXP", "0800"), ("上海虹桥", "AOH", "1345"),
                ("上海", "SHH", "1445"), ("广州南", "IZQ", "1015"),
                ("汕尾", "OGQ", "1400"), ("陆丰", "LLQ", "1400"),
            ]:
                rows.append({
                    "bureau_code": "B", "station_name": name,
                    "station_telecode": tele, "sale_time": t,
                    "flag1": "", "flag2": "",
                    "start_date": "20100101", "stop_date": "20991231",
                    "operate_time": "2026-01-01 00:00:00.000",
                })
            return self._json({"validateMessagesShowId": "_validatorMessage",
                               "status": True, "httpstatus": 200,
                               "data": rows, "messages": [],
                               "validateMessages": {}})

        if path.startswith("/__soldout/"):
            try:
                STATE["soldout_left"] = int(path.rsplit("/", 1)[1])
            except ValueError:
                return self._json({"ok": False}, 400)
            STATE["query_hits"] = 0
            STATE["query_times"] = []
            return self._json({"ok": True, "soldout_left": STATE["soldout_left"]})

        if path == "/__stats":
            ts = STATE["query_times"]
            rate = 0.0
            if len(ts) >= 2:
                span = ts[-1] - ts[0]
                if span > 0:
                    rate = (len(ts) - 1) / span
            gaps = [round((ts[i] - ts[i-1]) * 1000, 1) for i in range(1, len(ts))]
            return self._json({
                "query_hits": STATE["query_hits"],
                "soldout_left": STATE["soldout_left"],
                "rate_per_sec": round(rate, 2),
                "last_gaps_ms": gaps[-10:],
            })


        if path.endswith("/station_name.js"):
            # 优先用完整真实车站表（Tests/Fixtures/station_name.js）
            fp = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                              "Fixtures", "station_name.js")
            if os.path.exists(fp):
                body = open(fp, "rb").read()
            else:
                body = ("var station_names ='@bjb|北京北|VAP|beijingbei|bjb|0"
                        "@vnp|北京南|VNP|beijingnan|bjn|1"
                        "@aoh|上海虹桥|AOH|shanghaihongqiao|shhq|2';").encode()
            return self._send(body, ctype="application/javascript")

        if path == "/otn/leftTicket/init" or path == "/otn/login/init":
            return self._send(b"<!DOCTYPE html><html><body>mock init</body></html>",
                              ctype="text/html")

        if "/leftTicket/query" in path:
            STATE["query_hits"] += 1
            STATE["query_times"].append(time.time())
            if len(STATE["query_times"]) > 200:
                STATE["query_times"] = STATE["query_times"][-200:]
            if STATE["soldout_left"] > 0:
                # 真实 12306 无票时仍返回车次行，只是余票字段为 "--"
                STATE["soldout_left"] -= 1
                empty = [
                    make_row(secret="S1", code="G1", start="08:00", arrive="12:30",
                             dur="04:30", types="----------------"),
                    make_row(secret="S2", code="G3", start="09:15", arrive="13:50",
                             dur="04:35", types="----------------"),
                ]
                return self._json({
                    "httpstatus": 200,
                    "data": {"result": empty,
                             "map": {"VNP": "北京南", "AOH": "上海虹桥"}},
                    "messages": "", "status": True,
                })
            rows = [
                make_row(secret="S1", code="G1", start="08:00", arrive="12:30", dur="04:30"),
                make_row(secret="S2", code="G3", start="09:15", arrive="13:50", dur="04:35"),
                make_row(secret="S3", code="D5", start="10:00", arrive="17:00", dur="07:00",
                         types="IJO0W0", srrb="有"),
            ]
            return self._json({
                "httpstatus": 200,
                "data": {"result": rows,
                         "map": {"VNP": "北京南", "AOH": "上海虹桥"}},
                "messages": "",
                "status": True,
            })

        if path == "/otn/confirmPassenger/initDc":
            STATE["init_dc_hits"] += 1
            # 真实 12306 的 ticketInfoForPassengerForm 是 **JS 对象字面量（单引号）**，
            # 不是 JSON；客户端按单引号格式解析。
            html = f"""
<html><body><script>
var globalRepeatSubmitToken = '{STATE["repeat_token"]}';
var ticketInfoForPassengerForm = {{
  'leftTicketStr':'MOCK_LEFT_TICKET_STR',
  'key_check_isChange':'MOCK_KEY_CHECK',
  'train_location':'P1',
  'purpose_codes':'00',
  'train_date':'2026-12-09',
  'train_no':'24000G100',
  'station_train_code':'G1'
}};
</script></body></html>"""
            return self._send(html.encode(), ctype="text/html")

        if path == "/otn/confirmPassenger/queryOrderWaitTime":
            STATE["wait_hits"] += 1
            # 前两次返回排队中，第三次给出订单号
            if STATE["wait_hits"] < 3:
                return self._json({"status": True, "data": {
                    "queryOrderWaitTimeStatus": True, "count": 0,
                    "waitTime": 1, "requestId": 1, "waitCount": 2,
                    "tourFlag": "dc", "orderId": None, "msg": ""}})
            STATE["orders"] += 1
            return self._json({"status": True, "data": {
                "queryOrderWaitTimeStatus": True, "count": 0, "waitTime": -1,
                "requestId": 1, "waitCount": 0, "tourFlag": "dc",
                "orderId": "E123456789", "msg": ""}})

        if path == "/otn/confirmPassenger/getPassengerDTOs":
            return self._json({"status": True, "data": {
                "noLogin": "false",
                # 3 名乘客：便于验证「一个订单买多张票」
                "normal_passengers": [{
                    "passenger_name": "示例乘客",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199001011234",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138000",
                }, {
                    "passenger_name": "同行甲",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199002022345",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138001",
                }, {
                    "passenger_name": "同行乙",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199003033456",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138002",
                }]}})

        if "/passport/web/create-qr64" in path:
            return self._json({"image": QR_B64,
                               "result_message": "生成二维码成功",
                               "result_code": 0, "uuid": "MOCK-UUID-1234"})

        return self._send(b'{"status":true,"data":{}}')

    def do_POST(self):
        u = urlparse(self.path)
        path = u.path
        body = self._read_body()
        STATE["log"].append(("POST", path, body))

        # 服务端配置（queryUrl 是查询端点的权威来源）
        if "login/conf" in path:
            return self._json({"validateMessagesShowId": "_validatorMessage",
                               "status": True, "httpstatus": 200,
                               "data": {
                                   "queryUrl": "leftTicket/queryG",
                                   "is_uam_login": "Y", "is_sweep_login": "Y",
                                   "is_login_passCode": "N",
                                   "is_open_updateHBTime": "Y",
                                   "yy_ticket_query": "reservationTicket/query",
                                   "nowStr": "20261207161739",
                                   "now": 1796631459300,
                               },
                               "messages": [], "validateMessages": {}})

        # 候补订单（形状取自抓包 #898）
        if "afterNateOrder/queryQueue" in path:
            if STATE.get("no_waitlist"):
                return self._json({"status": True, "httpstatus": 200,
                                   "data": {}, "messages": [],
                                   "validateMessages": {}})
            return self._json({"validateMessagesShowId": "_validatorMessage",
                               "status": True, "httpstatus": 200,
                               "data": {"order": {
                                   "reserve_no": "EF0101081070052001",
                                   "status_code": "01", "status_name": "待支付",
                                   "rate": "30",
                                   "realize_limit_time": "2026-12-12 17:59:00",
                                   "prepay_amount": "497.5",
                                   "reserve_time": "2026-12-07",
                                   "trace_id": "C1_Y_7535634126564131782",
                                   "needs": [{
                                       "board_train_code": "Z281",
                                       "train_no": "330000Z28413",
                                       "from_station_name": "北京丰台",
                                       "to_station_name": "上海松江",
                                       "seat_name": "软卧", "seat_type": "4",
                                       "start_time": "19:10", "arrive_time": "08:44",
                                       "train_date": "2026-12-12",
                                       "train_date_str": "2026年12月12日",
                                       "batch_ticket_price": "497.5",
                                       "ticket_num": "",
                                       "status_code": "01", "status_name": "待支付"
                                   }],
                                   "passengers": [{
                                       "passenger_name": "张三",
                                       "passenger_id_no": "4415***********115",
                                       "ticket_type": "成人票",
                                       "ticket_type_code": "1"
                                   }]
                               }},
                               "messages": [], "validateMessages": {}})

        if path == "/__qr_success":
            STATE["qr_success"] = True
            STATE["qr_polls"] = 0
            return self._json({"ok": True})
        if path == "/__expire":
            STATE["expire_session"] = True
            return self._json({"ok": True})
        if path == "/__reset":
            STATE["expire_session"] = False
            STATE["wait_hits"] = 0
            return self._json({"ok": True})

        if path.endswith("/confirmPassenger/getPassengerDTOs"):
            return self._json({"status": True, "data": {
                "noLogin": "false",
                # 3 名乘客：便于验证「一个订单买多张票」
                "normal_passengers": [{
                    "passenger_name": "示例乘客",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199001011234",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138000",
                }, {
                    "passenger_name": "同行甲",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199002022345",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138001",
                }, {
                    "passenger_name": "同行乙",
                    "passenger_id_type_code": "1",
                    "passenger_id_no": "110101199003033456",
                    "passenger_type": "1",
                    "passenger_type_name": "成人",
                    "mobile_no": "13800138002",
                }]}})

        if "/passport/web/create-qr64" in path:
            return self._json({"image": QR_B64,
                               "result_message": "生成二维码成功",
                               "result_code": 0, "uuid": "MOCK-UUID-1234"})

        if path.endswith("/passport/web/checkqr"):
            if STATE.get("qr_success"):
                STATE["qr_polls"] = STATE.get("qr_polls", 0) + 1
                if STATE["qr_polls"] == 1:
                    return self._json({"result_message": "已扫码", "result_code": "1",
                                       "uamtk": "MOCK_QR_UAMTK"})
                return self._json({"result_message": "登录成功", "result_code": "2",
                                   "uamtk": "MOCK_QR_UAMTK"})
            return self._json({"result_message": "二维码状态查询成功",
                               "result_code": "0"})

        # 出票确认（抓包 #718：data.submitStatus = true）
        if path.endswith("/confirmPassenger/resultOrderForDcQueue"):
            return self._json({"status": True, "httpstatus": 200,
                               "data": {"submitStatus": True},
                               "messages": [], "validateMessages": {}})

        if path.endswith("/confirmPassenger/checkOrderInfo"):
            if not body.get("passengerTicketStr") or not body.get("oldPassengerStr"):
                return self._json({"status": False,
                                   "messages": "缺少参数: ['passengerTicketStr']"}, 200)
            return self._json({"validateMessagesShowId": "_validatorMessage",
                "status": True, "httpstatus": 200,
                "data": {"canChooseSeats": "Y", "isCanChooseMid": "N",
                         "smokeStr": "", "ifShowPassCodeTime": "1737",
                         "submitStatus": True, "canChooseBeds": "N",
                         "choose_Seats": "MO"},
                "messages": [], "validateMessages": {}})

        if path.endswith("/confirmPassenger/getQueueCountAsync") or \
           path.endswith("/confirmPassenger/getQueueCount"):
            STATE["queue_hits"] += 1
            # 校验参数名是否符合官方
            need = ["train_date", "train_no", "stationTrainCode", "seatType",
                    "fromStationTelecode", "toStationTelecode", "leftTicket",
                    "purpose_codes", "train_location"]
            missing = [k for k in need if k not in body]
            if missing:
                return self._json({"status": False,
                                   "messages": f"缺少参数: {missing}"}, 200)
            if STATE.get("expire_session"):
                return self._json({"status": True, "data": {
                    "count": "0", "ticket": "无", "op_2": "false",
                    "op_1": "false", "isRelogin": "Y"}})
            return self._json({"status": True, "data": {
                "count": "2", "ticket": "有", "op_2": "true",
                "op_1": "true", "isRelogin": "N"}})

        if path.endswith("/confirmPassenger/confirmSingleForQueueAsys"):
            STATE["confirm_hits"] += 1
            need = ["passengerTicketStr", "oldPassengerStr", "randCode",
                    "purpose_codes", "key_check_isChange", "leftTicketStr",
                    "train_location", "choose_seats", "seatDetailType"]
            missing = [k for k in need if k not in body]
            if missing:
                return self._json({"status": False,
                                   "messages": f"缺少参数: {missing}"})
            if "tour_flag" in body:
                return self._json({"status": False,
                                   "messages": "confirmSingleForQueueAsys 不应带 tour_flag"})
            if STATE["fail_confirm_times"] > 0:
                STATE["fail_confirm_times"] -= 1
                return self._json({"status": True, "data": {
                    "submitStatus": False, "errMsg": "mock 故意失败"}})
            return self._json({"status": True, "data": {
                "submitStatus": True, "errMsg": ""}})

        if path.endswith("/confirmPassenger/confirmSingleForQueue") or \
           path.endswith("/confirmPassenger/confirmSingle"):
            return self._json({"status": True, "data": {"submitStatus": True}})

        if path.endswith("/leftTicket/submitOrderRequest"):
            STATE["submit_hits"] += 1
            if not body.get("secretStr"):
                return self._json({"status": False, "messages": "缺少 secretStr"})
            if body.get("tour_flag") != "dc":
                return self._json({"status": False, "messages": "tour_flag 应为 dc"})
            return self._json({"status": True})

        if path.endswith("/uamauthclient"):
            return self._json({"result_code": 0, "newapptk": "MOCK_APP_TK",
                               "username": "mockuser"})

        if "/passport/web/uamtk" in path or path.endswith("/web/auth/uamtk"):
            return self._json({"result_code": 0, "newapptk": "MOCK_UAMTK"})

        return self._send(b'{"status":true,"data":{}}')


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8899
    srv = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    srv.daemon_threads = True
    print(f"mock 12306 listening on http://127.0.0.1:{port}", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
