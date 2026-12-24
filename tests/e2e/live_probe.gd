extends SceneTree
## Connects the app's own online client to a server and prints each step.
##   RSLUDO_E2E_URL=wss://host godot --headless --path . --script res://tests/e2e/live_probe.gd

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await process_frame
	var url := OS.get_environment("RSLUDO_E2E_URL")
	var router: Node = root.get_node_or_null("SceneRouter")
	if router:
		router.set("navigation_enabled", false)
	var service: Node = root.get_node_or_null("OnlineService")
	if service == null:
		print("(OnlineService autoload not loaded; using a fresh copy)")
		service = load("res://scripts/net/online_service.gd").new()
		root.add_child(service)
		await process_frame
	var start := Time.get_ticks_msec()
	var got := []
	service.connection_changed.connect(func(ok: bool, detail: String) -> void: print("[%d ms] connection_changed %s: %s" % [Time.get_ticks_msec() - start, ok, detail]))
	service.message_received.connect(func(m: Dictionary) -> void:
		got.append(str(m.get("type", "")))
		print("[%d ms] <- %s %s" % [Time.get_ticks_msec() - start, m.get("type", ""), m.get("reason", "")]))
	service.set("_reconnect_token", "")
	service.set("_session_token", "")
	print("connect_server -> ", service.connect_server(url, "Probe"))
	var socket_states := {}
	while Time.get_ticks_msec() - start < 20000 and not got.has("WELCOME"):
		var s: int = (service.get("_socket") as WebSocketPeer).get_ready_state()
		if not socket_states.has(s):
			socket_states[s] = true
			print("[%d ms] socket state %d" % [Time.get_ticks_msec() - start, s])
		await process_frame
	var ok := got.has("WELCOME")
	if ok:
		service.create_room(2)
		while Time.get_ticks_msec() - start < 30000 and not got.has("ROOM_CREATED"):
			await process_frame
		ok = got.has("ROOM_CREATED")
		service.leave_room()
		for i in 30:
			await process_frame
	var peer: WebSocketPeer = service.get("_socket")
	print("close code %d reason '%s'" % [peer.get_close_code(), peer.get_close_reason()])
	print("RESULT: ", "CONNECTED" if ok else "FAILED")
	service.disconnect_server()
	quit(0 if ok else 1)
