CREATE TABLE IF NOT EXISTS `d_garages` (
  `id` int(11) NOT NULL AUTO_INCREMENT,
  `name` varchar(50) NOT NULL,
  `location` varchar(100) NOT NULL,
  `spawn_location` varchar(100) NOT NULL,
  `vehicles` text NOT NULL,
  `type` enum('car','helicopter','boat') NOT NULL,
  `blip` tinyint(1) NOT NULL DEFAULT 1,
  `job` varchar(50) NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB AUTO_INCREMENT=1 DEFAULT CHARSET=latin1 COLLATE=latin1_swedish_ci;

CREATE TABLE IF NOT EXISTS `d_outfits` (
  `job` varchar(50) NOT NULL,
  `grade` int(11) NOT NULL,
  `gender` varchar(6) NOT NULL,
  `outfit` text NOT NULL,
  PRIMARY KEY (`job`, `grade`, `gender`)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `d_duty` (
  `identifier` varchar(100) NOT NULL,
  `job` varchar(50) NOT NULL,
  `on_duty` tinyint(1) NOT NULL,
  PRIMARY KEY (`identifier`)
) ENGINE=InnoDB;

ALTER TABLE jobs
ADD COLUMN `stash_location` TEXT DEFAULT NULL,
ADD COLUMN `stash_capacity` INT(11) DEFAULT 0,
ADD COLUMN `stash_slots` INT(11) DEFAULT 0,
ADD COLUMN `job_menu` TEXT DEFAULT NULL,
ADD COLUMN `job_points` TEXT DEFAULT NULL,
ADD COLUMN `job_blip` TEXT DEFAULT NULL,
ADD COLUMN `job_duty` TEXT DEFAULT NULL;
