This is a project called serial-test for FPGA arty 35t board (revC) to test CPU andan IP for die-2-die connection . 

it is a github repo.

The goal is to have a CPU running a small monitoring system or small shell OS on a risc-v cpu with DDR3 memory and freertos.

the cpu has to be the  cva5 with 8kb cache . a clone is in thefolder , it shouldbe a made a submodule

the cpu subsystem will have a rom with smal os in 12kbyte or 16byte : let use free rtos.

Now something specfific , the system bus connects CPU , ROM, uart , timer , but also the pulp serial link.
 parameter for serial link : #channel=2 ,#lanes=8 ,#wires=36 , Max bandwidth = 16Gbps @250MHz


in one side of the serial link there is the CPU host on the other  side there is the serial link :clone under "serial_link" : should be made a submodule . 



Goal #1 : build system and assemble IP , provide memory map , the project will be using vivado : /home/leo/prj/2025.2/Vivado/bin/vivado
          produce the RTL and the TCL source files to load project into vivado , link with the DDR3mig for the arty7 35T.
	  so we have 2 serial_link instances connected inside the FPGA it should be representative of external connection , so no re-using of clocks or cheat signals beyond strict IF wires .   
	  generalview of the system in one line: uart <--> bus <--> cpu <--> cache <--> bus <-->serial_link <--> serial link <--> DDR3 mig  

Goal #2 : grab free-rtos from net and build ROM image for the system memory map.

Goal #3 : simulate with iverilog or vivado xsim , and validate we have a boot message on uart and we can peek&poke the DDR3 memory.

Goal #4 : build vivado .bit file for arty 37 board , by calling vivado synth+implementation+bit file generation   

