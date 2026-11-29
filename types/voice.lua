--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@meta

---@alias VoiceRangeName 'whisper' | 'normal' | 'shout'
---@alias VoiceTalkMode false | 'voice' | 'radio'
---@alias NotifyKind 'info' | 'success' | 'error' | 'warning'
---@alias AcousticOcclusionKind 'clear' | 'doorway' | 'door' | 'window' | 'wall' | 'around'

---@class VoiceRangesConfig
---@field whisper number
---@field normal number
---@field shout number

---@class VoiceQualityConfig
---@field bitrateKbps number
---@field noiseSuppression boolean
---@field autoGain boolean
---@field echoCancellation boolean
---@field packetLossProtection boolean
---@field silentWhenQuiet boolean

---@class CrowdQualityStep
---@field listeners number
---@field bitrateKbps number

---@class VoiceBotSettings
---@field waitSeconds number
---@field maxCalls number
---@field audioLinks string[]
---@field maxSeconds number
---@field maxMB number

---@class VoiceDataConfig
---@field pushToTalkKey string
---@field cycleRangeKey string
---@field ranges VoiceRangesConfig
---@field fullVolumeWithin number
---@field sideSeparation number
---@field deadCanTalk boolean
---@field maxVoices number
---@field quality VoiceQualityConfig
---@field crowdQuality CrowdQualityStep[]
---@field voiceBot VoiceBotSettings

---@class MegaphoneDataConfig
---@field rangeMultiplier number
---@field carMuffle number

---@class RadioDataConfig
---@field pushToTalkKey string
---@field clearWithin number
---@field maxRange number
---@field minFrequency number
---@field maxFrequency number
---@field bitrateKbps number
---@field talkEmote boolean | string
---@field staticVolume number
---@field distortion number
---@field speakerRange number

---@class SpeakerDataConfig
---@field model string
---@field links string[]
---@field volume number
---@field range number
---@field maxRange number
---@field drawDistance number
---@field maxPerPlayer number
---@field maxPlaced number

---@class EnvironmentMuffleConfig
---@field doorway number
---@field door number
---@field window number
---@field wall number
---@field around number
---@field car number

---@class EnvironmentDataConfig
---@field rooms boolean
---@field walls boolean
---@field cars boolean
---@field water boolean
---@field echo boolean
---@field headphone3D boolean
---@field muffle EnvironmentMuffleConfig
---@field debug boolean

---@class SoundParamNumberSpec
---@field [1] number min
---@field [2] number max
---@field [3] number default

---@alias SoundParamSpec SoundParamNumberSpec | string[]

---@class SoundBlockInstance
---@field [1]? string blockType
---@field type? string
---@field [string] any

---@alias SoundRecipe SoundBlockInstance[]

---@class SoundRecipeLimits
---@field blocks number
---@field sources number
---@field depth number
---@field sourceBlocks table<string, boolean>

---@class ValidationParamSpec
---@field [1] string name
---@field [2] 'bool' | 'id' | 'int' | 'number' | 'string' | 'enum' | 'vec3'
---@field [3]? any minOrAllowed
---@field [4]? any maxOrDefault
---@field [5]? any defaultValue

---@class SecureEventOptions
---@field rateLimit? number
---@field burst? number
---@field whileDead? boolean
---@field allowUnloaded? boolean
---@field params? ValidationParamSpec[]
---@field onReject? fun(src: integer, reason?: string)

---@class QboxPlayerData
---@field citizenid string
---@field source integer
---@field charinfo? { firstname?: string, lastname?: string }
---@field metadata? { isdead?: boolean, inlaststand?: boolean }
---@field job? { name?: string, onduty?: boolean }

---@class QboxPlayer
---@field PlayerData QboxPlayerData

---@class PlayerVoiceRecord
---@field src integer
---@field citizenId string
---@field identity string
---@field range VoiceRangeName
---@field joined boolean
---@field speaking boolean
---@field dead boolean
---@field coords? vector3
---@field bucket integer

---@class LineQualitySpec
---@field clear number
---@field range number

---@class LineSpec
---@field key? string
---@field track? string
---@field rx? boolean
---@field sameWorld? boolean
---@field pickup? boolean
---@field minMembers? integer
---@field bitrateKbps? integer
---@field quality? LineQualitySpec
---@field speakerRange? number
---@field margin? number
---@field hold? number
---@field recipe? SoundRecipe | false
---@field world? boolean
---@field owner? string

---@class WorldVoiceAt
---@field coords? vector3 | number[]
---@field netId? integer
---@field offset? vector3 | number[]
---@field model? string
---@field slot? integer

---@class RadioStateSnapshot
---@field on boolean
---@field freq? number | false
---@field speaker boolean
---@field jammed boolean

---@class SpeakerCarBinding
---@field net integer
---@field offset number[]
---@field rot number[]

---@class SpeakerView
---@field id integer
---@field model string
---@field coords number[]
---@field rot number[]
---@field net? integer
---@field offset? number[]
---@field carRot? number[]
---@field song? string
---@field playing boolean
---@field volume number
---@field range number

---@class SpeakerSaveRecord
---@field model string
---@field coords number[]
---@field rot number[]
---@field onCar? boolean
---@field last? number[]
---@field link? string
---@field volume number
---@field range number
---@field owner? string
---@field bucket integer

---@class AcousticResult
---@field muffle number
---@field via? number[]
---@field viaEnt? integer
---@field through AcousticOcclusionKind
---@field echo? number
---@field glass? boolean
---@field water? boolean
---@field carWall? boolean
---@field direct? boolean
---@field blocked? boolean

