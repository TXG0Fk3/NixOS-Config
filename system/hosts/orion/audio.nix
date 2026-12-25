{ pkgs, ... }:

{
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };

    # Virtual microphone: WebRTC echo cancel -> RNNoise VAD -> voice-band gate -> RMS compressor
    extraConfig.pipewire."99-input-denoising" = {
      "context.modules" = [
        {
          name = "libpipewire-module-echo-cancel";
          args = {
            "library.name" = "aec/libspa-aec-webrtc";
            "monitor.mode" = true;
            "audio.rate" = 48000;
            "audio.position" = [ "MONO" ];
            "aec.args" = {
              "webrtc.extended_filter" = true;
              "webrtc.high_pass_filter" = true;
              "webrtc.noise_suppression" = false;
              "webrtc.voice_detection" = false;
              "webrtc.gain_control" = false;
            };
            "capture.props" = {
              "node.name" = "echo_cancel_capture";
              # Pinned to my physical mic to avoid feedback loops; update if I switch microphones
              "target.object" = "alsa_input.usb-3142_fifine_Headset-00.mono-fallback";
              "node.passive" = true;
              "media.class" = "Stream/Input/Audio/Internal";
            };
            "source.props" = {
              "node.name" = "echo_cancel_source";
              "node.description" = "Echo-Cancel Mic (Internal)";
              "node.passive" = true;
              "media.class" = "Audio/Source";
              "priority.session" = 100;
            };
            "sink.props" = {
              "node.passive" = true;
              "media.class" = "Stream/Input/Audio/Internal";
            };
          };
        }
        {
          name = "libpipewire-module-filter-chain";
          args = {
            "node.description" = "Clean Microphone";
            "media.name" = "Clean Microphone";
            "filter.graph" = {
              nodes = [
                {
                  type = "ladspa";
                  name = "rnnoise_vad";
                  plugin = "${pkgs.rnnoise-plugin.ladspa}/lib/ladspa/librnnoise_ladspa.so";
                  label = "noise_suppressor_mono";
                  control = {
                    "VAD Threshold (%)" = 88.0;
                    "VAD Grace Period (ms)" = 200.0;
                    "Retroactive VAD Grace (ms)" = 40.0;
                  };
                }
                {
                  type = "ladspa";
                  name = "gate";
                  plugin = "${pkgs.ladspaPlugins}/lib/ladspa/gate_1410.so";
                  label = "gate";
                  control = {
                    "LF key filter (Hz)" = 120.0;
                    "HF key filter (Hz)" = 6000.0;
                    "Threshold (dB)" = -58.0;
                    "Attack (ms)" = 5.0;
                    "Hold (ms)" = 220.0;
                    "Decay (ms)" = 150.0;
                    "Range (dB)" = -90.0;
                  };
                }
                {
                  type = "ladspa";
                  name = "compressor";
                  plugin = "${pkgs.ladspaPlugins}/lib/ladspa/sc4m_1916.so";
                  label = "sc4m";
                  control = {
                    "RMS/peak" = 0.0;
                    "Attack time (ms)" = 10.0;
                    "Release time (ms)" = 150.0;
                    "Threshold level (dB)" = -22.0;
                    "Ratio (1:n)" = 4.0;
                    "Knee radius (dB)" = 5.0;
                    "Makeup gain (dB)" = 8.0;
                  };
                }
              ];
              links = [
                {
                  output = "rnnoise_vad:Output";
                  input = "gate:Input";
                }
                {
                  output = "gate:Output";
                  input = "compressor:Input";
                }
              ];
            };
            "audio.rate" = 48000;
            "audio.position" = [ "MONO" ];
            "capture.props" = {
              "node.name" = "capture.clean_mic";
              "target.object" = "echo_cancel_source";
              "node.passive" = true;
              "media.class" = "Stream/Input/Audio/Internal";
            };
            "playback.props" = {
              "node.name" = "clean_mic";
              "media.class" = "Audio/Source";
            };
          };
        }
      ];
    };

    extraConfig.pipewire."99-low-latency" = {
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.quantum" = 256;
        "default.clock.min-quantum" = 64;
        "default.clock.max-quantum" = 2048;
      };
    };

    extraConfig.pipewire-pulse."99-low-latency" = {
      "pulse.properties" = {
        "pulse.min.req" = "256/48000";
        "pulse.default.req" = "256/48000";
        "pulse.max.req" = "2048/48000";
        "pulse.min.quantum" = "256/48000";
        "pulse.max.quantum" = "2048/48000";
      };
    };
  };
}
