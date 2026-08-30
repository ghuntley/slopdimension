// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/slop_dimension"
import topbar from "../vendor/topbar"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const ChatScroll = {
  mounted() {
    this.nearBottom = true
    this.el.addEventListener("scroll", () => {
      this.nearBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight < 120
    })
    this.el.scrollTop = this.el.scrollHeight
  },
  updated() {
    if (this.nearBottom) this.el.scrollTo({top: this.el.scrollHeight, behavior: "smooth"})
  }
}

const ChannelIntro = {
  mounted() {
    this.media = this.el.querySelector("#channel-media")
    this.intro = this.el.querySelector("#channel-intro")
    this.initialPeriod = true

    this.showIntro = () => {
      if (this.initialPeriod) return
      window.clearTimeout(this.fadeTimer)
      if (this.intro) this.intro.dataset.introVisible = "true"
    }

    this.hideIntro = () => {
      if (this.initialPeriod) return
      window.clearTimeout(this.fadeTimer)
      this.fadeTimer = window.setTimeout(() => {
        if (this.intro) this.intro.dataset.introVisible = "false"
      }, 80)
    }

    this.media?.addEventListener("mouseenter", this.showIntro)
    this.media?.addEventListener("mouseleave", this.hideIntro)
    this.intro?.addEventListener("mouseenter", this.showIntro)
    this.intro?.addEventListener("mouseleave", this.hideIntro)
    this.initialTimer = window.setTimeout(() => {
      this.initialPeriod = false
      if (this.intro) this.intro.dataset.introVisible = "false"
    }, 5000)
  },

  destroyed() {
    window.clearTimeout(this.initialTimer)
    window.clearTimeout(this.fadeTimer)
    this.media?.removeEventListener("mouseenter", this.showIntro)
    this.media?.removeEventListener("mouseleave", this.hideIntro)
    this.intro?.removeEventListener("mouseenter", this.showIntro)
    this.intro?.removeEventListener("mouseleave", this.hideIntro)
  }
}

const BroadcastPlayer = {
  mounted() {
    this.video = null
    this.webrtcFrame = this.el.querySelector?.("[data-transport='webrtc']") || null
    this.hlsFrame = this.el.querySelector?.("[data-transport='hls']") || null
    this.forceHLS = new URLSearchParams(window.location.search).get("media_transport") === "hls"
    this.activeFrame = this.webrtcFrame || this.hlsFrame || this.el
    this.fullscreenTarget = document.querySelector(this.el.dataset.fullscreenTarget) || this.el

    this.syncControls = () => {
      const playButton = document.querySelector(this.el.dataset.playControl || "#player-toggle")
      const muteButton = document.querySelector(this.el.dataset.muteControl || "#player-mute-toggle")
      const fullscreenButton = document.querySelector(this.el.dataset.fullscreenControl || "#player-fullscreen-toggle")

      if (fullscreenButton) {
        const fullscreen = document.fullscreenElement === this.fullscreenTarget
        fullscreenButton.dataset.fullscreen = fullscreen ? "true" : "false"
        fullscreenButton.setAttribute("aria-label", fullscreen ? "Exit fullscreen" : "Enter fullscreen")
      }

      if (!this.video) return

      if (playButton) {
        playButton.dataset.playerState = this.video.paused ? "paused" : "playing"
        playButton.setAttribute("aria-label", this.video.paused ? "Play live video" : "Pause live video")
      }

      if (muteButton) {
        muteButton.dataset.muted = this.video.muted ? "true" : "false"
        muteButton.setAttribute("aria-label", this.video.muted ? "Unmute live video" : "Mute live video")
      }

    }

    this.connectVideo = (frame = this.activeFrame) => {
      try {
        this.video = frame?.contentDocument?.querySelector("#video") || null
        if (!this.video) return
        this.video.addEventListener("play", this.syncControls)
        this.video.addEventListener("pause", this.syncControls)
        this.video.addEventListener("volumechange", this.syncControls)
        this.syncControls()
      } catch (_error) {
        this.video = null
      }
    }

    this.activate = (frame, transport) => {
      if (!frame) return
      this.activeFrame = frame
      this.el.dataset.activeTransport = transport
      if (this.webrtcFrame) this.webrtcFrame.classList.toggle("opacity-0", frame !== this.webrtcFrame)
      if (this.hlsFrame) this.hlsFrame.classList.toggle("opacity-0", frame !== this.hlsFrame)
      this.connectVideo(frame)
    }

    this.connectWebRTC = () => {
      if (this.forceHLS) return
      try {
        const video = this.webrtcFrame?.contentDocument?.querySelector("#video")
        if (!video) return
        const promote = () => {
          if (video.readyState >= 2 && video.srcObject) this.activate(this.webrtcFrame, "webrtc")
        }
        video.addEventListener("playing", promote, {once: true})
        video.addEventListener("loadeddata", promote, {once: true})
        promote()
      } catch (_error) {}
    }

    this.fallbackToHLS = () => {
      if (this.el.dataset.activeTransport !== "webrtc") this.activate(this.hlsFrame, "hls")
    }

    this.togglePlayback = () => {
      if (!this.video) this.connectVideo()
      if (!this.video) return
      if (this.video.paused) this.video.play().catch(() => {})
      else this.video.pause()
    }

    this.toggleMute = () => {
      if (!this.video) this.connectVideo()
      if (!this.video) return
      this.video.muted = !this.video.muted
      this.syncControls()
    }

    this.toggleFullscreen = () => {
      if (document.fullscreenElement) {
        document.exitFullscreen?.()
      } else if (this.fullscreenTarget.requestFullscreen) {
        this.fullscreenTarget.requestFullscreen()
      } else {
        const video = this.activeFrame?.contentDocument?.querySelector("#video")
        video?.webkitEnterFullscreen?.()
      }
    }

    this.webrtcFrame?.addEventListener("load", this.connectWebRTC)
    this.hlsFrame?.addEventListener("load", () => {
      if (this.el.dataset.activeTransport === "hls") this.connectVideo(this.hlsFrame)
    })
    this.el.addEventListener("channel:toggle-playback", this.togglePlayback)
    this.el.addEventListener("channel:toggle-mute", this.toggleMute)
    this.el.addEventListener("channel:toggle-fullscreen", this.toggleFullscreen)
    document.addEventListener("fullscreenchange", this.syncControls)
    if (this.webrtcFrame && !this.forceHLS) {
      this.el.dataset.activeTransport = "connecting"
      this.webrtcTimer = window.setTimeout(this.fallbackToHLS, 2500)
      this.connectWebRTC()
    } else if (this.hlsFrame) {
      this.activate(this.hlsFrame, "hls")
    } else {
      this.connectVideo()
    }
  },

  destroyed() {
    if (this.video) {
      this.video.removeEventListener("play", this.syncControls)
      this.video.removeEventListener("pause", this.syncControls)
      this.video.removeEventListener("volumechange", this.syncControls)
    }
    document.removeEventListener("fullscreenchange", this.syncControls)
    window.clearTimeout(this.webrtcTimer)
  }
}

const ReactionPress = {
  mounted() {
    this.holdDelay = null
    this.holdInterval = null
    this.activeButton = null
    this.mediaId = this.el.dataset.mediaId

    this.sendReaction = (button, pulses) => {
      const mediaId = this.el.dataset.mediaId
      const reaction = button?.dataset.reactionKind
      if (!mediaId || !reaction) return

      this.pushEvent("react", {
        media_id: mediaId,
        reaction,
        pulses,
      })
    }

    this.stopHolding = () => {
      window.clearTimeout(this.holdDelay)
      window.clearInterval(this.holdInterval)
      this.holdDelay = null
      this.holdInterval = null
      this.activeButton = null
    }

    this.onPointerDown = event => {
      if (event.button !== 0) return
      const button = event.target.closest("[data-reaction-kind]")
      if (!button || !this.el.contains(button)) return

      event.preventDefault()
      this.stopHolding()
      this.activeButton = button
      button.setPointerCapture?.(event.pointerId)
      this.sendReaction(button, 1)

      this.holdDelay = window.setTimeout(() => {
        this.sendReaction(button, 2)
        this.holdInterval = window.setInterval(() => this.sendReaction(button, 2), 250)
      }, 300)
    }

    this.onClick = event => {
      const button = event.target.closest("[data-reaction-kind]")
      if (!button || !this.el.contains(button)) return
      if (event.detail === 0) this.sendReaction(button, 1)
    }

    this.el.addEventListener("pointerdown", this.onPointerDown)
    this.el.addEventListener("click", this.onClick)
    window.addEventListener("pointerup", this.stopHolding)
    window.addEventListener("pointercancel", this.stopHolding)
  },

  updated() {
    const mediaId = this.el.dataset.mediaId
    if (mediaId !== this.mediaId) {
      this.stopHolding()
      const confettiId = this.el.id.replace(/-reaction-controls$/, "-reaction-confetti")
      const confetti = document.getElementById(confettiId)
      confetti?.replaceChildren()
      if (confetti) confetti.dataset.burstTotal = "0"
    }
    this.mediaId = mediaId
  },

  destroyed() {
    this.stopHolding()
    this.el.removeEventListener("pointerdown", this.onPointerDown)
    this.el.removeEventListener("click", this.onClick)
    window.removeEventListener("pointerup", this.stopHolding)
    window.removeEventListener("pointercancel", this.stopHolding)
  }
}

const ReactionConfetti = {
  mounted() {
    this.reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.el.dataset.burstTotal = "0"

    this.handleEvent("media_reaction_burst", payload => {
      const controlsId = this.el.id.replace(/-reaction-confetti$/, "-reaction-controls")
      const currentMediaId = document.getElementById(controlsId)?.dataset.mediaId
      if (!currentMediaId || String(payload.media_id) !== currentMediaId) return

      const requested = Math.max(1, Math.min(Number(payload.pulses) || 1, 4))
      const count = this.reducedMotion.matches ? 1 : requested
      this.el.dataset.burstTotal = String(Number(this.el.dataset.burstTotal) + requested)

      for (let index = 0; index < count; index += 1) this.spawn(payload.reaction)
    })
  },

  spawn(reaction) {
    while (this.el.childElementCount >= 80) this.el.firstElementChild?.remove()

    const particle = document.createElement("span")
    particle.className = `reaction-particle reaction-particle-${reaction}`
    if (this.reducedMotion.matches) particle.classList.add("reaction-particle-reduced")
    particle.textContent = reaction === "like" ? "♥" : "▼"
    particle.style.setProperty("--reaction-x", `${8 + Math.random() * 84}%`)
    particle.style.setProperty("--reaction-drift", `${-90 + Math.random() * 180}px`)
    particle.style.setProperty("--reaction-rotation", `${-35 + Math.random() * 70}deg`)
    particle.style.setProperty("--reaction-scale", `${0.75 + Math.random() * 0.85}`)
    particle.style.setProperty("--reaction-delay", `${Math.random() * 90}ms`)
    this.el.appendChild(particle)

    particle.addEventListener("animationend", () => particle.remove(), {once: true})
    window.setTimeout(() => particle.remove(), 2200)
  }
}

const TVTuner = {
  mounted() {
    const requestedChannel = new URL(window.location.href).searchParams.get("channel")

    if (!requestedChannel) {
      this.pushEvent("resume_channel", {
        slug: window.localStorage.getItem("slopdimension:last-channel") || "",
      })
    }

    this.rememberChannel()
  },

  updated() {
    this.rememberChannel()
  },

  rememberChannel() {
    const slug = this.el.dataset.channelSlug
    if (slug) window.localStorage.setItem("slopdimension:last-channel", slug)
  }
}
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {
    ...colocatedHooks,
    BroadcastPlayer,
    ChannelIntro,
    ChatScroll,
    ReactionConfetti,
    ReactionPress,
    TVTuner,
  },
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}
