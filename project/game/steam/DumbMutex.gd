class_name DumbMutex
# Very simple mutex, which is async and not reentrant (important!)
# Should be used only on async contexts

# A holder that awaits a Steam signal which never arrives would wedge every
# other waiter forever, so after this long the lock is given away anyway.
const MAX_HOLD_MSEC := 5000

var locked := false
var last_lock := 0

func lock() -> void:
	while locked:
		await Global.wait(0.1)
		if Time.get_ticks_msec() - last_lock > MAX_HOLD_MSEC:
			push_error("Mutex held for too long, letting it through.")
			break
	locked = true
	last_lock = Time.get_ticks_msec()

func unlock() -> void:
	# Not asserting it was locked: the escape hatch above can hand the lock to a
	# second holder, and then both of them unlock it.
	locked = false
