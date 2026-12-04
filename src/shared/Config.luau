--!strict
-- Config: единый реестр параметров плейса "Camera test Place" и протокола жестов QPC (Question, Point, Command).
-- Расположение: ReplicatedStorage > Modules > Shared > Config

export type WeaponStats = {
	Damage: number,
	MaxAmmo: number,
	ReloadTime: number,
	Range: number,
	FireCooldown: number,
	TotalMagazines: number,
}

export type MeleeStats = {
	Range: number,
	LightDamage: number,
	HeavyDamage: number,
	Cooldown: number,
	LightKnockback: number,
	HeavyKnockback: number,
	BlockDamageMultiplier: number,
}

export type QPCRootType = "Question" | "Point" | "Command"

export type QPCMotion =
	"AskStatus"
| "AskReady"
| "PointExact"
| "PointArea"
| "PointEnemy"
| "CmdExecute"
| "CmdHold"
| "CmdSupply"
| "CmdCopy"
| "ReportClear"
| "CmdNegative"

export type QPCSubOption = {
	Key: number,
	Id: string,
	Label: string,
	Phrase: string,
	RootType: QPCRootType,
	Motion: QPCMotion,
	RequiresTargetPos: boolean,
	CanTargetUnit: boolean, -- может ли команда быть адресована конкретному напарнику (Single) при наведении прицела
}

export type QPCCategory = {
	Key: number,
	RootType: QPCRootType,
	Label: string,
	Options: { QPCSubOption },
}

local QPC_TREE: { QPCCategory } = {
	{
		Key = 1,
		RootType = "Question",
		Label = "1. QUESTION",
		Options = {
			{
				Key = 1,
				Id = "1.1",
				Label = "1. STATUS?",
				Phrase = "Status check",
				RootType = "Question",
				Motion = "AskStatus",
				RequiresTargetPos = false,
				CanTargetUnit = true,
			},
			{
				Key = 2,
				Id = "1.2",
				Label = "2. READY?",
				Phrase = "Ready to breach",
				RootType = "Question",
				Motion = "AskReady",
				RequiresTargetPos = true,
				CanTargetUnit = true,
			},
		},
	},
	{
		Key = 2,
		RootType = "Point",
		Label = "2. POINT",
		Options = {
			{
				Key = 1,
				Id = "2.1",
				Label = "1. EXACT",
				Phrase = "Pointing here",
				RootType = "Point",
				Motion = "PointExact",
				RequiresTargetPos = true,
				CanTargetUnit = false,
			},
			{
				Key = 2,
				Id = "2.2",
				Label = "2. AREA",
				Phrase = "Watch this sector",
				RootType = "Point",
				Motion = "PointArea",
				RequiresTargetPos = true,
				CanTargetUnit = false,
			},
			{
				Key = 3,
				Id = "2.3",
				Label = "3. ENEMY",
				Phrase = "Hostile target",
				RootType = "Point",
				Motion = "PointEnemy",
				RequiresTargetPos = true,
				CanTargetUnit = false,
			},
		},
	},
	{
		Key = 3,
		RootType = "Command",
		Label = "3. COMMAND",
		Options = {
			{
				Key = 1,
				Id = "3.1",
				Label = "1. EXECUTE",
				Phrase = "Move up",
				RootType = "Command",
				Motion = "CmdExecute",
				RequiresTargetPos = true,
				CanTargetUnit = true,
			},
			{
				Key = 2,
				Id = "3.2",
				Label = "2. HOLD",
				Phrase = "Hold position and stay quiet",
				RootType = "Command",
				Motion = "CmdHold",
				RequiresTargetPos = false,
				CanTargetUnit = true,
			},
			{
				Key = 3,
				Id = "3.3",
				Label = "3. SUPPLY",
				Phrase = "Need supplies or med",
				RootType = "Command",
				Motion = "CmdSupply",
				RequiresTargetPos = true,
				CanTargetUnit = true,
			},
		},
	},
}

local QPC_BY_ID: { [string]: QPCSubOption } = {
	["1.1"] = QPC_TREE[1].Options[1],
	["1.2"] = QPC_TREE[1].Options[2],
	["2.1"] = QPC_TREE[2].Options[1],
	["2.2"] = QPC_TREE[2].Options[2],
	["2.3"] = QPC_TREE[2].Options[3],
	["3.1"] = QPC_TREE[3].Options[1],
	["3.2"] = QPC_TREE[3].Options[2],
	["3.3"] = QPC_TREE[3].Options[3],

	-- Системные ответы (быстрый отклик по клавише 0 и ответы ИИ-напарников / союзников)
	["3.0"] = {
		Key = 0,
		Id = "3.0",
		Label = "0. COPY",
		Phrase = "Copy ready",
		RootType = "Command",
		Motion = "CmdCopy",
		RequiresTargetPos = false,
		CanTargetUnit = false,
	},
	["2.0"] = {
		Key = 0,
		Id = "2.0",
		Label = "CLEAR",
		Phrase = "Position clear",
		RootType = "Point",
		Motion = "ReportClear",
		RequiresTargetPos = false,
		CanTargetUnit = false,
	},
	["3.9"] = {
		Key = 0,
		Id = "3.9",
		Label = "NEGATIVE",
		Phrase = "Disregard / Cancel",
		RootType = "Command",
		Motion = "CmdNegative",
		RequiresTargetPos = false,
		CanTargetUnit = false,
	},
}

local Config = {
	Interaction = {
		ClientRayDistance = 9, -- дистанция проверки интерактивных объектов камерой (DoorA1, TVA1, Weapon, DebugState)
		ServerMaxDistance = 15, -- максимальная дистанция проверки на сервере
		ServerCooldown = 0.15, -- защита от спама взаимодействием
	},

	Weapons = {
		PistolA1 = {
			Damage = 35,
			MaxAmmo = 17,
			ReloadTime = 1.1,
			Range = 200,
			FireCooldown = 1 / 6.5,
			TotalMagazines = 5,
		} :: WeaponStats,
	},

	Melee = {
		Fists = {
			Range = 5.2,
			LightDamage = 16,
			HeavyDamage = 38,
			Cooldown = 0.34,
			LightKnockback = 14,
			HeavyKnockback = 34,
			BlockDamageMultiplier = 0.35,
		} :: MeleeStats,
	},

	-- Допустимое смещение между камерой клиента и HumanoidRootPart при выстреле/ударе
	ShotOriginTolerance = 10,

	CustomWalkAnimId = "rbxassetid://86300940890400",

	-- Протокол тактических жестов QPC (Question = 1, Point = 2, Command = 3)
	QPC = {
		QuickCopyId = "3.0",
		ClearReportId = "2.0",
		NegativeId = "3.9",
		EnemyContactId = "2.3",

		MaxBroadcastDistance = 42, -- радиус передачи жестовых сигналов в отряде (в стадах)
		Cooldown = 10, -- preset text rate-limit; do not reduce independently on the client
		TargetRayDistance = 85, -- дальность луча прицела при указании точки/сектора/напарника

		Tree = QPC_TREE,
		ById = QPC_BY_ID,

		-- Тайминги двухфазной процедурной анимации левой руки (Left Shoulder + Neck) для R6
		Kinematics = {
			Phase1Duration = 0.20, -- Фаза 1: подъем левой руки (Q = вверх, P = влево, C = вправо к груди)
			Phase2Duration = 0.46, -- Фаза 2: смысловой жест (выпад в точку, сканирование сектора, взмах приказа)
			ReturnDuration = 0.24, -- Фаза 3: плавный возврат руки в боевую стойку / на оружие
		},
	},
}

function Config.GetQPCGesture(id: string): QPCSubOption?
	return QPC_BY_ID[id]
end

return Config
